import Foundation
import Observation
import RecompStudioCore

/// The form for a new, imported or existing project.
@MainActor @Observable
final class ProjectEditorModel: Identifiable {
    enum Mode { case create, importing, edit }

    let mode: Mode
    let issues: [String]
    let manifest: URL?
    private(set) var draft: ProjectDraft
    private(set) var error: AppError?
    private(set) var isSaving = false
    private(set) var progress: HashProgress?

    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private var original: Project?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The title in the game itself, which can differ from the name of the file.
    private(set) var gameTitle: String?
    @ObservationIgnored private let readTitle: (GameSource) async -> String?
    @ObservationIgnored private var titleTask: Task<Void, Never>?
    @ObservationIgnored private var nameEdited = false
    @ObservationIgnored private var rexNameEdited = false
    @ObservationIgnored private var folderChosen = false
    @ObservationIgnored private var folderTask: Task<Void, Never>?

    /// A new project starts with its game, which gives it a name.
    init(creatingFrom source: GameSource, in store: any ProjectStoring, readTitle: @escaping (GameSource) async -> String?) {
        mode = .create
        issues = []
        manifest = nil
        self.store = store
        self.readTitle = readTitle
        draft = ProjectDraft(folder: URL(filePath: "/"))
        use(source)
    }

    init(importing proposal: ImportProposal, store: any ProjectStoring) {
        mode = .importing
        issues = proposal.issues
        manifest = proposal.manifest
        self.store = store
        readTitle = { _ in nil }
        draft = proposal.draft
        rexNameEdited = true
        folderChosen = true
    }

    init(editing project: Project, store: any ProjectStoring) {
        mode = .edit
        issues = []
        manifest = nil
        self.store = store
        readTitle = { _ in nil }
        original = project
        rexNameEdited = true
        folderChosen = true
        draft = ProjectDraft(folder: project.folder)
        draft.displayName = project.displayName
        draft.rexName = project.rexName
        draft.details = project.details
        draft.origin = project.origin
        draft.rexProjectFolder = project.rexProjectFolder
        draft.gameSource = project.gameSource
        draft.entrypointPath = project.entrypointPath
        draft.outputFolder = project.outputFolder
        draft.sdkVersion = project.sdkVersion
    }

    var title: String {
        switch mode {
        case .create: "New Project"
        case .importing: "Import ReXGlue Project"
        case .edit: "Edit Project"
        }
    }

    var saveTitle: String {
        switch mode {
        case .create: "Create"
        case .importing: "Import"
        case .edit: "Save"
        }
    }

    // MARK: Fields

    var displayName: String {
        get { draft.displayName }
        set {
            guard newValue != draft.displayName else { return }
            nameEdited = true
            setName(newValue)
        }
    }

    private func setName(_ name: String) {
        draft.displayName = name
        guard !rexNameEdited else { return }
        draft.rexName = ProjectNaming.suggestedRexName(for: name)
        updateFolder()
    }

    /// Takes the name from the game, unless the person has written one.
    private func use(_ source: GameSource) {
        draft.gameSource = source
        draft.entrypointPath = source.defaultEntrypoint
        guard mode == .create else { return }
        gameTitle = nil
        if !nameEdited { setName(ProjectNaming.name(of: source)) }
        titleTask?.cancel()
        titleTask = Task {
            let title = await readTitle(source)
            guard !Task.isCancelled, !isSaving, draft.gameSource == source else { return }
            gameTitle = title
            if !nameEdited { setName(ProjectNaming.name(of: source, title: title)) }
        }
    }

    /// The title in the game, when it is another one than the project's name.
    var otherTitle: String? { gameTitle.flatMap { $0 == draft.displayName ? nil : $0 } }

    var rexName: String {
        get { draft.rexName }
        set {
            // A text field can write back the value it shows, which is not an edit.
            guard newValue != draft.rexName else { return }
            rexNameEdited = true
            draft.rexName = newValue
            updateFolder()
        }
    }

    var details: String {
        get { draft.details }
        set { draft.details = newValue }
    }

    var rexNameProblem: String? {
        if draft.rexName.isEmpty { return draft.displayName.isEmpty ? nil : "Enter a name that starts with a letter." }
        return ProjectNaming.isValidRexName(draft.rexName) ? nil : "Start with a letter. Use only A to Z, digits and _."
    }

    var canSave: Bool {
        !isSaving && !draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && ProjectNaming.isValidRexName(draft.rexName) && (mode != .create || draft.gameSource != nil) && draft.folder.path != "/"
    }

    var outputFolder: URL { draft.outputFolder ?? ProjectDraft.defaultOutputFolder(for: draft.folder, origin: draft.origin) }

    private func updateFolder() {
        guard !folderChosen else { return }
        folderTask?.cancel()
        let name = ProjectNaming.isValidRexName(draft.rexName) ? draft.rexName : ""
        folderTask = Task {
            let folder = await store.suggestedFolder(for: name)
            if !Task.isCancelled, !folderChosen { draft.folder = folder }
        }
    }

    // MARK: Choosing files

    func chooseFolder() {
        Task {
            if let url = await FilePicker.folder(title: "Project Folder", message: "Choose an empty folder for this project's data, outside the game folder.", start: draft.folder.deletingLastPathComponent(), canCreate: true) {
                folderChosen = true
                draft.folder = url
            }
        }
    }

    func chooseOutputFolder() {
        Task {
            if let url = await FilePicker.folder(title: "Output Folder", message: "Choose an empty folder for generated code and builds, outside the game folder.", start: draft.folder.deletingLastPathComponent(), canCreate: true) {
                draft.outputFolder = url
            }
        }
    }

    func useDefaultOutputFolder() { draft.outputFolder = nil }

    func chooseGameSource() {
        Task {
            guard let url = await FilePicker.gameSource(start: draft.gameSource?.url.deletingLastPathComponent()) else { return }
            attempt {
                use(try GameSourceDetector.detect(url))
            }
        }
    }

    func chooseExecutable() {
        Task {
            guard let url = await FilePicker.executable(start: draft.gameSource?.url) else { return }
            attempt {
                try ExecutableChecker.check(url)
                (draft.gameSource, draft.entrypointPath) = GameSource.containing(url, current: draft.gameSource)
            }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do {
            try work()
            error = nil
        } catch {
            self.error = AppError.wrap(error, title: "The file could not be used", suggestion: "Choose another file.")
        }
    }

    func clearGameSource() {
        draft.gameSource = nil
        draft.entrypointPath = nil
        error = nil
    }

    func clearExecutable() {
        draft.entrypointPath = nil
        error = nil
    }

    /// The path inside a package or disc image.
    var pathInImage: String {
        get { draft.entrypointPath ?? "" }
        set { draft.entrypointPath = newValue.isEmpty ? nil : newValue }
    }

    // MARK: Saving

    func save(finished: @escaping (Project, _ isNew: Bool) -> Void) {
        guard canSave else { return }
        isSaving = true
        error = nil
        let (stream, continuation) = AsyncStream<HashProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let progressTask = Task { for await value in stream { progress = value } }
        task = Task {
            defer {
                continuation.finish()
                progressTask.cancel()
                isSaving = false
                progress = nil
            }
            do {
                let handler: HashProgressHandler = { continuation.yield($0) }
                if var project = original {
                    project.displayName = draft.displayName
                    project.rexName = draft.rexName
                    project.details = draft.details
                    project.gameSource = draft.gameSource
                    project.entrypointPath = draft.entrypointPath
                    project.outputFolder = outputFolder
                    finished(try await store.save(project, progress: handler), false)
                } else {
                    finished(try await store.create(draft, progress: handler), true)
                }
            } catch is CancellationError {
                // The form stays open with its values.
            } catch {
                self.error = AppError.wrap(error, title: "The project could not be saved", suggestion: "Check the values and try again.")
            }
        }
    }

    func cancelSave() { task?.cancel() }
}
