import Foundation

/// Changes the parts of a manifest that XRecomp360 manages and leaves every other line as it is.
public enum RexManifestEditor {
    /// Sets `[project].game_root` and `[entrypoint].file_path`. Both must be lines of their own, as `rexglue init` writes them.
    public static func settingGame(in text: String, gameRoot: String, entrypoint: String) throws -> String {
        var table = ""
        var changed: Set<String> = []
        var lines = text.components(separatedBy: "\n")
        for (index, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                table = line
            } else if table.hasPrefix("[project]"), line.wholeMatch(of: /game_root\s*=.*/) != nil {
                lines[index] = "game_root = \(quoted(gameRoot))"
                changed.insert("game_root")
            } else if table.hasPrefix("[entrypoint]"), line.wholeMatch(of: /file_path\s*=.*/) != nil {
                lines[index] = "file_path = \(quoted(entrypoint))"
                changed.insert("file_path")
            }
        }
        let result = lines.joined(separator: "\n")
        // Read it back, so that a manifest in another form is reported instead of damaged.
        let check = RexManifestReader.parse(result, url: URL(filePath: "/manifest.toml"))
        guard changed.count == 2, check.gameRoot == gameRoot, check.entrypointPath == entrypoint else {
            throw AppError(
                title: "The game paths in the manifest could not be changed",
                explanation: "The manifest is not in the form that rexglue init writes, so XRecomp360 left it as it is.",
                suggestion: "Set game_root to “\(gameRoot)” and file_path to “\(entrypoint)” in the manifest yourself."
            )
        }
        return result
    }

    // MARK: Tables

    struct Release {
        var name: String
        var gameRoot: String
        var entrypoint: String
        var include: String
    }

    /// A header and the lines below it. The first part has no header.
    private struct Part {
        var header: String?
        var lines: [String]

        func value(_ key: String) -> String? {
            lines.first { $0.trimmingCharacters(in: .whitespaces).split(separator: "=").first?.trimmingCharacters(in: .whitespaces) == key }
                .flatMap { line in line.firstIndex(of: "=").map { line[line.index(after: $0)...].trimmingCharacters(in: .whitespaces) } }
        }
    }

    private static func parts(_ text: String) throws -> [Part] {
        var result = [Part(header: nil, lines: [])]
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.contains("\"\"\""), !trimmed.contains("'''") else { throw unusual("It has a text of several lines.") }
            // The closing line of an array over several lines does not start with [.
            if trimmed.hasPrefix("["), trimmed.contains("]"), !trimmed.hasSuffix(",") { result.append(Part(header: trimmed.split(separator: "#").first.map { $0.trimmingCharacters(in: .whitespaces) }, lines: [line])) } else { result[result.count - 1].lines.append(line) }
        }
        return result
    }

    private static func join(_ parts: [Part]) -> String {
        parts.flatMap(\.lines).joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
    }

    private static func unusual(_ reason: String) -> AppError {
        AppError(title: "The manifest could not be changed", explanation: "\(reason) XRecomp360 left it as it is.", suggestion: "Change the manifest yourself, or create the project files again.")
    }

    /// Adds a file to `includes` of the main executable, and keeps the entries that are there.
    static func settingInclude(in text: String, _ path: String) throws -> String {
        var parts = try parts(text)
        guard let index = parts.firstIndex(where: { $0.header == "[entrypoint]" }) else { throw unusual("It has no [entrypoint] table.") }
        parts[index].lines = try including(path, in: parts[index])
        return join(parts)
    }

    private static func including(_ path: String, in part: Part) throws -> [String] {
        let entry = quoted(path)
        var lines = part.lines
        guard let value = part.value("includes") else {
            lines.insert("includes = [\(entry)]", at: (lines.lastIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? 0) + 1)
            return lines
        }
        if value.contains(entry) { return lines }
        guard value.hasPrefix("["), value.hasSuffix("]"), let line = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("includes") }) else {
            throw unusual("Its includes are not on one line.")
        }
        let inner = value.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
        lines[line] = "includes = [\(inner.isEmpty ? entry : inner.hasSuffix(",") ? "\(inner) \(entry)" : "\(inner), \(entry)")]"
        return lines
    }

    /// Adds a DLL module, or updates the one with the same guest path.
    static func settingModule(in text: String, name: String, guestPath: String, file: String, include: String?, table: UInt32? = nil) throws -> String {
        var parts = try parts(text)
        if let index = parts.firstIndex(where: { $0.header == "[[modules]]" && $0.value("guest_path") == quoted(guestPath) }) {
            if let line = parts[index].lines.firstIndex(where: { $0.hasPrefix("file_path") }) { parts[index].lines[line] = "file_path = \(quoted(file))" }
            if let include { parts[index].lines = try including(include, in: parts[index]) }
            parts[index].lines = placing(table, in: parts[index])
            return join(parts)
        }
        parts.append(Part(header: "[[modules]]", lines: [
            "", "[[modules]]", "file_path = \(quoted(file))", "guest_path = \(quoted(guestPath))", "out_directory_path = \(quoted("generated/\(name)"))", "includes = [\(include.map(quoted) ?? "")]",
        ]))
        parts[parts.count - 1].lines = placing(table, in: parts[parts.count - 1])
        return join(parts)
    }

    /// Sets the place of the function table of the main executable. `nil` leaves it to ReXGlue.
    static func settingTable(in text: String, _ table: UInt32?) throws -> String {
        var parts = try parts(text)
        guard let index = parts.firstIndex(where: { $0.header == "[entrypoint]" }) else { throw unusual("It has no [entrypoint] table.") }
        let lines = placing(table, in: parts[index])
        if lines == parts[index].lines { return text }
        parts[index].lines = lines
        return join(parts)
    }

    /// A place that somebody else wrote stays.
    private static func placing(_ table: UInt32?, in part: Part) -> [String] {
        let mark = "  # placed by XRecomp360"
        var lines = part.lines.filter { !($0.hasPrefix("function_table_base") && $0.hasSuffix(mark)) }
        if let table, part.value("function_table_base").map({ $0.hasSuffix("# placed by XRecomp360") }) ?? true {
            lines.insert("function_table_base = \(table.hexAddress)\(mark)", at: (lines.lastIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? 0) + 1)
        }
        return lines
    }

    /// Takes out DLL modules that are not in the project any more.
    static func removingModules(in text: String, except guestPaths: [String]) -> String {
        guard let parts = try? parts(text), parts.contains(where: { $0.header == "[[modules]]" }) else { return text }
        var kept: [Part] = [], skips = false
        for part in parts {
            if part.header == "[[modules]]" { skips = !guestPaths.map(quoted).contains(part.value("guest_path") ?? "") } else if part.header?.hasPrefix("[modules.") != true, part.header?.hasPrefix("[[modules.") != true { skips = false }
            if !skips { kept.append(part) }
        }
        return join(kept)
    }

    /// Writes one `[variant.<name>]` table for each release, as ReXGlue's guide for variants describes.
    static func settingReleases(in text: String, releases: [Release]) throws -> String {
        var parts = try parts(text).filter { $0.header?.hasPrefix("[variant.") != true }
        // Own includes and address tables belong to one release, and the app cannot know which.
        if let entrypoint = parts.first(where: { $0.header == "[entrypoint]" }), let includes = entrypoint.value("includes") {
            let own = "\(ProjectFiles.configFolder)/default.toml"
            guard includes == "[]" || includes == "[\(quoted(own))]" else { throw unusual("Its [entrypoint] table includes other files, and they belong to one release only.") }
        }
        parts.removeAll { $0.header == "[entrypoint]" }
        if let other = parts.compactMap(\.header).first(where: { $0 != "[project]" && $0 != "[vector_math]" && $0 != "[analysis]" }) {
            throw unusual("Its table \(other) belongs to one release only.")
        }
        guard let project = parts.firstIndex(where: { $0.header == "[project]" }) else { throw unusual("It has no [project] table.") }
        parts[project].lines.removeAll { $0.trimmingCharacters(in: .whitespaces).hasPrefix("game_root") }
        if parts[0].value("out_directory_path") == nil { parts[0].lines += ["out_directory_path = \"generated\"", ""] }
        for release in releases {
            parts.append(Part(header: "[variant.\(release.name)]", lines: [
                "", "[variant.\(release.name)]", "game_root = \(quoted(release.gameRoot))", "", "[variant.\(release.name).entrypoint]", "file_path = \(quoted(release.entrypoint))", "includes = [\(quoted(release.include))]",
            ]))
        }
        while parts[parts.count - releases.count - 1].lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { parts[parts.count - releases.count - 1].lines.removeLast() }
        return join(parts)
    }

    /// A TOML basic string.
    static func quoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case _ where scalar.value < 0x20 || scalar.value == 0x7F: result += String(format: "\\u%04X", scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }
}
