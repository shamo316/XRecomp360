import Foundation
import Testing
@testable import RecompStudioCore

@Suite struct ProjectStoreTests {
    let sandbox: Sandbox
    init() throws { sandbox = try Sandbox() }

    @Test func createsSavesAndReopens() async throws {
        let game = try sandbox.game()
        var project = try await sandbox.store().create(sandbox.draft(game: game))
        // A new store reads everything from disk, as after a restart.
        #expect(try await sandbox.store().open(project.id) == project)

        project.displayName = "O'Brien \"; DROP TABLE project; -- 例 🌙"
        project.details = "Line one\nLine two"
        let saved = try await sandbox.store().save(project)
        #expect(try await sandbox.store().open(project.id) == saved)
        #expect(saved.displayName == project.displayName)
        #expect(try await sandbox.store().list().first?.displayName == project.displayName)
        let events = try await sandbox.store().events(for: project.id, limit: 10)
        #expect(events.map(\.message) == ["Changed: name, description", "Project created"])
    }

    @Test func savesWithoutGameFiles() async throws {
        let project = try await sandbox.store().create(sandbox.draft())
        #expect(project.gameSource == nil)
        #expect(try await sandbox.store().checkSource(project.id) == .notChosen)
        // Only the data file exists. ReXGlue's folder is not created early.
        #expect(try FileManager.default.contentsOfDirectory(atPath: project.folder.path) == ["recompstudio.sqlite"])
    }

    @Test func keepsProjectsSeparate() async throws {
        let store = sandbox.store()
        let first = try await store.create(sandbox.draft("One", folder: "projects/one", game: sandbox.game("g1", content: "1")))
        var second = try await store.create(sandbox.draft("Two", folder: "projects/two", game: sandbox.game("g2", content: "2")))
        second.details = "only here"
        _ = try await store.save(second)
        #expect(try await store.load(first.id) == first)
        #expect(try await store.events(for: first.id, limit: 10).count == 1)
        #expect(first.outputFolder != second.outputFolder)
    }

    @Test func rebuildsTheLibraryAndFollowsMovedProjects() async throws {
        let project = try await sandbox.store().create(sandbox.draft())
        try FileManager.default.removeItem(at: sandbox.url("support"))
        let store = sandbox.store()
        #expect(try await store.list().isEmpty)
        #expect(try await store.openExisting(at: project.folder).id == project.id)

        let moved = sandbox.url("projects/moved")
        try FileManager.default.moveItem(at: project.folder, to: moved)
        guard case .unavailable = try await store.list().first?.state else { Issue.record("A moved project must be unavailable"); return }
        let reopened = try await store.openExisting(at: moved)
        #expect(reopened.outputFolder.path == moved.appending(path: "rexglue").path)
        #expect(try await store.list().count == 1)
    }

    @Test func keepsProjectsWhenTheStandardFolderChanges() async throws {
        let sandbox = try Sandbox(), library = sandbox.url("support/library.sqlite"), logger = AppLogger(folder: sandbox.url("logs"))
        let old = try sandbox.folder("RecompStudio Projects"), new = sandbox.url("XRecomp360 Projects")
        let game = try sandbox.game(), before = ProjectStore(libraryURL: library, logger: logger, projectsFolder: { old })
        let project = try await before.create(sandbox.draft(folder: "RecompStudio Projects/example", game: game))
        try await before.setActiveProject(project.id)

        let after = ProjectStore(libraryURL: library, logger: logger, projectsFolder: { new })
        #expect(try await after.activeProjectID() == project.id)
        #expect(try await after.list().map(\.state) == [.ready(.present)])
        var opened = try await after.open(project.id)
        #expect(opened == project)
        opened.details = "Changed"
        #expect(try await after.save(opened).folder == project.folder)
        #expect(!FileManager.default.fileExists(atPath: new.path))

        var draft = sandbox.draft("Second Game")
        draft.folder = await after.suggestedFolder(for: "example")
        #expect(draft.folder.path == new.appending(path: "example").path)
        _ = try await after.create(draft)
        #expect(try await after.list().count == 2)
        #expect(try await after.load(project.id).folder == project.folder)
    }

    @Test func refusesACopyOfAListedProject() async throws {
        let store = sandbox.store()
        let project = try await store.create(sandbox.draft())
        let copy = sandbox.url("projects/copy")
        try FileManager.default.copyItem(at: project.folder, to: copy)
        await #expect(throws: AppError.self) { try await store.openExisting(at: copy) }
        await #expect(throws: AppError.self) { try await store.openExisting(at: sandbox.root) }
    }

    @Test func rejectsBadDraftsAndLeavesNothingBehind() async throws {
        let store = sandbox.store()
        let game = try sandbox.game()
        var drafts: [ProjectDraft] = []
        var draft = sandbox.draft(); draft.displayName = "  "; drafts.append(draft)
        draft = sandbox.draft(); draft.rexName = "3n"; drafts.append(draft)
        draft = sandbox.draft(folder: "game/project", game: game); drafts.append(draft)
        draft = sandbox.draft(game: game); draft.outputFolder = sandbox.url("game/out"); drafts.append(draft)
        draft = sandbox.draft(); draft.outputFolder = sandbox.url("projects"); drafts.append(draft)
        try sandbox.file("wrong/default.xex", "MZ")
        draft = sandbox.draft(game: sandbox.url("wrong")); drafts.append(draft)
        draft = sandbox.draft(game: game); draft.entrypointPath = "../wrong/default.xex"; drafts.append(draft)
        // A disc image inside the project folder, and a source that is not the kind it claims.
        draft = sandbox.draft(); draft.gameSource = GameSource(kind: .package, url: try sandbox.file("wrong/a.bin", "LIVE")); draft.folder = sandbox.url("wrong"); drafts.append(draft)
        draft = sandbox.draft(); draft.gameSource = GameSource(kind: .discImage, url: sandbox.url("wrong/a.bin")); drafts.append(draft)
        for draft in drafts {
            await #expect(throws: AppError.self) { try await store.create(draft) }
        }
        #expect(!FileManager.default.fileExists(atPath: sandbox.url("projects").path))
        #expect(try await store.list().isEmpty)
    }

    @Test func removesOnlyItsOwnFilesWhenCreationFails() async throws {
        // The library path is a folder, so the last step of creation fails.
        try sandbox.folder("support/library.sqlite")
        try sandbox.file("projects/keep.txt", "keep")
        await #expect(throws: AppError.self) { try await sandbox.store().create(sandbox.draft(folder: "projects/deep/example")) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: sandbox.url("projects").path) == ["keep.txt"])
    }

    @Test func cancellingCreationWritesNothing() async throws {
        try sandbox.file("big/default.xex", Data("XEX2".utf8) + Data(count: FileFingerprinter.chunkSize * 64))
        let draft = sandbox.draft(game: sandbox.url("big"))
        let store = sandbox.store()
        let (progress, continuation) = AsyncStream<HashProgress>.makeStream()
        let task = Task { try await store.create(draft) { continuation.yield($0) } }
        for await _ in progress { break }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(!FileManager.default.fileExists(atPath: draft.folder.path))
    }

    @Test func noticesChangedAndMissingExecutables() async throws {
        let store = sandbox.store()
        let project = try await store.create(sandbox.draft(game: sandbox.game(content: "aaaa")))
        guard case .unchanged = try await store.checkSource(project.id) else { Issue.record("Expected unchanged"); return }

        try sandbox.file("game/default.xex", "XEX2bbbb")
        guard case .changed = try await store.checkSource(project.id) else { Issue.record("Expected changed"); return }
        _ = try await store.acceptCurrentSource(project.id)
        guard case .unchanged = try await store.checkSource(project.id) else { Issue.record("Expected accepted"); return }

        try FileManager.default.removeItem(at: sandbox.url("game/default.xex"))
        guard case .missing = try await store.checkSource(project.id) else { Issue.record("Expected missing"); return }
        #expect(try await store.list().first?.state == .ready(.missing))
    }

    @Test func remembersAndClearsTheActiveProject() async throws {
        let project = try await sandbox.store().create(sandbox.draft())
        try await sandbox.store().setActiveProject(project.id)
        #expect(try await sandbox.store().activeProjectID() == project.id)
        try await sandbox.store().removeFromLibrary(project.id)
        #expect(try await sandbox.store().activeProjectID() == nil)
        #expect(FileManager.default.fileExists(atPath: project.folder.appending(path: "recompstudio.sqlite").path))
    }

    private func manifest(root: String, file: String) -> String {
        "[project]\nname = \"ext\"\nsdk_version = \"0.16.1\"\ngame_root = \"\(root)\"\n[entrypoint]\nfile_path = \"\(file)\"\n"
    }

    @Test func importsWithoutTouchingOriginals() async throws {
        let game = try sandbox.game()
        try sandbox.file("ext/ext_manifest.toml", manifest(root: "../game", file: "../game/default.xex"))
        let imported = sandbox.url("ext")
        let gameBefore = try await sandbox.snapshot(game), importedBefore = try await sandbox.snapshot(imported)

        let store = sandbox.store()
        var project = try await store.importReXGlueProject(at: imported)
        #expect(project.origin == .importedReXGlue)
        #expect(project.sdkVersion == "0.16.1")
        #expect(project.entrypointPath == "default.xex")
        #expect(project.rexProjectFolder?.path == imported.path)
        project.details = "edited"
        _ = try await store.save(project)
        _ = try await store.checkSource(project.id)
        try await store.removeFromLibrary(project.id)

        #expect(try await sandbox.snapshot(game) == gameBefore)
        #expect(try await sandbox.snapshot(imported) == importedBefore)
    }

    @Test func importsAndTracksAPackageWithoutAChecksum() async throws {
        let package = try sandbox.file("package", "LIVE made up")
        let url = try sandbox.file("ext/ext_manifest.toml", manifest(root: "../package", file: "default.xex"))
        let store = sandbox.store()
        let proposal = try await store.proposeImport(manifest: url)
        #expect(proposal.issues.isEmpty)
        let project = try await store.create(proposal.draft)
        #expect(project.gameSource?.kind == .package)
        #expect(project.entrypointPath == "default.xex")
        #expect(project.executable == nil)
        guard case .unchanged(let record) = try await store.checkSource(project.id) else { Issue.record("Expected unchanged"); return }
        #expect(record.sha256 == nil)
        #expect(record.byteCount == 12)

        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: package.path)
        guard case .changed = try await store.checkSource(project.id) else { Issue.record("Expected changed"); return }
        #expect(try await store.list().first?.state == .ready(.changed))
    }

    @Test func usesTheEntrypointFolderWithoutGameRoot() async throws {
        let game = try sandbox.game()
        let url = try sandbox.file("ext/ext_manifest.toml", "[project]\nname = \"ext\"\nsdk_version = \"0.16.1\"\n[entrypoint]\nfile_path = \"../game/default.xex\"\n")
        let proposal = try await sandbox.store().proposeImport(manifest: url)
        #expect(proposal.issues.isEmpty)
        #expect(proposal.draft.gameSource?.url.path == game.path)
        #expect(proposal.draft.entrypointPath == "default.xex")
    }

    @Test func switchesBetweenKindsOfSource() async throws {
        let store = sandbox.store()
        var project = try await store.create(sandbox.draft(game: sandbox.game()))
        project.gameSource = try GameSourceDetector.detect(sandbox.file("package", "PIRS"))
        project = try await store.save(project)
        guard case .unchanged(let record) = try await store.checkSource(project.id) else { Issue.record("Expected unchanged"); return }
        #expect(record.url.lastPathComponent == "package")
        #expect(record.sha256 == nil)
        project.gameSource = nil
        project.entrypointPath = nil
        project = try await store.save(project)
        #expect(try await store.checkSource(project.id) == .notChosen)
    }

    @Test func reportsMissingFilesOnImport() async throws {
        let url = try sandbox.file("ext/ext_manifest.toml", manifest(root: "assets", file: "assets/default.xex"))
        let proposal = try await sandbox.store().proposeImport(manifest: url)
        #expect(proposal.issues.count == 1)
        #expect(proposal.draft.gameSource == nil)
        #expect(proposal.draft.entrypointPath == nil)
    }

    @Test func rejectsWritingInsideAnImportedProject() async throws {
        let url = try sandbox.file("ext/ext_manifest.toml", manifest(root: "a", file: "a/default.xex"))
        let store = sandbox.store()
        var draft = try await store.proposeImport(manifest: url).draft
        draft.outputFolder = sandbox.url("ext/generated")
        await #expect(throws: AppError.self) { try await store.create(draft) }
        draft.outputFolder = nil
        draft.folder = sandbox.url("ext/studio")
        await #expect(throws: AppError.self) { try await store.create(draft) }
    }
}
