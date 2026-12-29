import AppKit
import XRecomp360Core

/// Native open panels.
@MainActor
enum FilePicker {
    static func folder(title: String, message: String, start: URL? = nil, canCreate: Bool = false) async -> URL? {
        await run(title: title, message: message, start: start, folders: true, files: false, canCreate: canCreate)
    }

    /// Every file can be chosen, so that a wrong one gets an explanation instead of being greyed out.
    static func file(title: String, message: String, start: URL? = nil) async -> URL? {
        await run(title: title, message: message, start: start, folders: false, files: true, canCreate: false)
    }

    /// A folder, package or disc image.
    static func gameSource(start: URL?) async -> URL? {
        await run(title: "Game", message: "Choose a folder with Xbox 360 game files, a package or a disc image. XRecomp360 only reads it.", start: start, folders: true, files: true, canCreate: false)
    }

    /// One or more games.
    static func games() async -> [URL]? {
        await runs(title: "Games", message: "Choose one or more games: folders with Xbox 360 game files, packages or disc images. XRecomp360 only reads them.", start: nil, folders: true, files: true, canCreate: false, several: true)
    }

    /// Add-ons of one game. They have no ending, so a folder with them can be chosen as well.
    static func addOns(start: URL?) async -> [URL]? {
        await runs(title: "Add-ons", message: "Choose the add-ons (DLC) of this game, or a folder with them. XRecomp360 only reads them.", start: start, folders: true, files: true, canCreate: false, several: true)
    }

    static func executable(start: URL?) async -> URL? {
        await file(title: "Xbox 360 Executable", message: "Choose the game's main executable, usually default.xex. XRecomp360 only reads it.", start: start)
    }

    static func save(title: String, name: String) async -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        return await panel.begin() == .OK ? panel.url : nil
    }

    private static func run(title: String, message: String, start: URL?, folders: Bool, files: Bool, canCreate: Bool) async -> URL? {
        await runs(title: title, message: message, start: start, folders: folders, files: files, canCreate: canCreate, several: false)?.first
    }

    private static func runs(title: String, message: String, start: URL?, folders: Bool, files: Bool, canCreate: Bool, several: Bool) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        panel.prompt = "Choose"
        panel.canChooseDirectories = folders
        panel.canChooseFiles = files
        panel.canCreateDirectories = canCreate
        panel.allowsMultipleSelection = several
        panel.directoryURL = start
        return await panel.begin() == .OK ? panel.urls : nil
    }
}

extension GameSource {
    /// `default.xex` when the folder has it. For a package or disc image, the usual name, not checked.
    var defaultEntrypoint: String? {
        kind == .folder ? ExecutableChecker.defaultExecutable(in: url)?.lastPathComponent : "default.xex"
    }

    /// Keeps the current folder when the executable is inside it, and otherwise uses the executable's own folder.
    static func containing(_ file: URL, current: GameSource?) -> (GameSource, String) {
        if let current, current.kind == .folder, let path = PathValidator.relativePath(of: file, in: current.url) { return (current, path) }
        return (GameSource(kind: .folder, url: file.deletingLastPathComponent()), file.lastPathComponent)
    }
}
