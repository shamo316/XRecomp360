import Foundation

/// Keeps project data and original game files apart.
public enum PathValidator {
    /// The real path of a location, with symbolic links resolved for the part that exists.
    public static func canonicalPath(_ url: URL) -> String {
        var existing = url.standardizedFileURL
        var missing: [String] = []
        while existing.path != "/" {
            if let resolved = realpath(existing.path, nil) {
                defer { free(resolved) }
                return missing.reversed().reduce(String(cString: resolved)) { ($0 as NSString).appendingPathComponent($1) }
            }
            missing.append(existing.lastPathComponent)
            existing.deleteLastPathComponent()
        }
        return url.standardizedFileURL.path
    }

    /// True when `inner` is `outer` or lies below it. Letter case is ignored, as on a standard Mac disk.
    public static func contains(_ outer: URL, _ inner: URL) -> Bool {
        let outerParts = parts(outer), innerParts = parts(inner)
        return innerParts.starts(with: outerParts)
    }

    private static func parts(_ url: URL) -> [String] {
        (canonicalPath(url) as NSString).pathComponents
            .map { $0.precomposedStringWithCanonicalMapping.lowercased() }
    }

    /// The path of `inner` below `outer`, or `nil` when it is not inside.
    public static func relativePath(of inner: URL, in outer: URL) -> String? {
        let lexical = (inner.standardizedFileURL.path, outer.standardizedFileURL.path + "/")
        if lexical.0.hasPrefix(lexical.1) { return String(lexical.0.dropFirst(lexical.1.count)) }
        let innerParts = parts(inner), outerParts = parts(outer)
        guard innerParts.count > outerParts.count, innerParts.starts(with: outerParts) else { return nil }
        return (canonicalPath(inner) as NSString).pathComponents.dropFirst(outerParts.count).joined(separator: "/")
    }

    /// Rejects a folder the app would write to when it overlaps the original game files.
    public static func checkSeparate(_ folder: URL, role: String, from game: URL?) throws {
        guard let game else { return }
        let inside = contains(game, folder)
        guard inside || contains(folder, game) else { return }
        throw AppError(
            title: "The \(role) and the game files overlap",
            explanation: inside
                ? "\(folder.path) is inside the game folder \(game.path)."
                : "The game at \(game.path) is inside \(folder.path).",
            suggestion: "Choose a \(role) somewhere else, so that XRecomp360 never writes next to your original game files."
        )
    }

    public static func checkEmptyOrNew(_ folder: URL, role: String) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) else { return }
        guard isDirectory.boolValue else {
            throw AppError(
                title: "The \(role) is a file",
                explanation: "\(folder.path) already exists and is not a folder.",
                suggestion: "Choose an empty folder or a new name."
            )
        }
        let contents: [String]
        do {
            contents = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        } catch {
            throw AppError.wrap(error, title: "The \(role) could not be read", suggestion: "Choose a folder you have access to.")
        }
        guard contents.allSatisfy({ $0 == ".DS_Store" }) else {
            throw AppError(
                title: "The \(role) is not empty",
                explanation: "\(folder.path) already contains files.",
                suggestion: "Choose an empty folder or a new name. To add a project that is already there, use Open Existing Project."
            )
        }
    }
}
