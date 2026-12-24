import Foundation
@testable import RecompStudioCore

/// A temporary folder that is removed with the value.
final class Sandbox: Sendable {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "RecompStudioTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func url(_ path: String) -> URL { root.appending(path: path) }

    @discardableResult
    func folder(_ path: String) throws -> URL {
        let url = root.appending(path: path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func file(_ path: String, _ data: Data) throws -> URL {
        let url = url(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    @discardableResult
    func file(_ path: String, _ text: String) throws -> URL { try file(path, Data(text.utf8)) }

    /// A made up game folder. It holds no game data.
    func game(_ path: String = "game", content: String = "made up") throws -> URL {
        try file("\(path)/default.xex", "XEX2" + content)
        try file("\(path)/data/level.bin", "level")
        return url(path)
    }

    func store() -> ProjectStore {
        let projects = url("projects")
        return ProjectStore(libraryURL: url("support/library.sqlite"), logger: AppLogger(folder: url("logs")), projectsFolder: { projects })
    }

    func draft(_ name: String = "Example Game", folder: String = "projects/example", game: URL? = nil) -> ProjectDraft {
        var draft = ProjectDraft(folder: url(folder))
        draft.displayName = name
        draft.rexName = "example"
        draft.gameSource = game.map { GameSource(kind: .folder, url: $0) }
        draft.entrypointPath = game == nil ? nil : "default.xex"
        return draft
    }

    /// Path, size, content hash and modification date of every file below a folder.
    func snapshot(_ folder: URL) async throws -> [String: String] {
        var result: [String: String] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            let url = folder.appending(path: path)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            let date = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = attributes[.size] as? Int ?? -1
            let isFolder = attributes[.type] as? FileAttributeType == .typeDirectory
            let hash = isFolder ? "folder" : try await FileFingerprinter.fingerprint(url).sha256 ?? "none"
            result[path] = "\(hash) \(size) \(date)"
        }
        return result
    }
}
