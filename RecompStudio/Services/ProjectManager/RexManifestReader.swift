import Foundation

public struct RexManifest: Sendable, Equatable {
    public struct Issue: Sendable, Equatable {
        public var line: Int?
        public var key: String
        public var message: String

        public var text: String { line.map { "Line \($0): \(message)" } ?? message }
    }

    public var url: URL
    public var name: String?
    public var sdkVersion: String?
    public var gameRoot: String?
    public var entrypointPath: String?
    public var issues: [Issue] = []

    /// Paths in a manifest are relative to the folder that holds it.
    public func resolve(_ path: String) -> URL {
        URL(filePath: path, relativeTo: url.deletingLastPathComponent()).standardizedFileURL
    }
}

/// Reads the four values an import needs. It is not a general TOML parser: it accepts single line
/// quoted strings, and reports every other form instead of guessing.
public enum RexManifestReader {
    private static let wanted: Set<String> = [
        "project.name", "project.sdk_version", "project.game_root", "entrypoint.file_path",
    ]

    public static func manifests(in folder: URL) throws -> [URL] {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        } catch {
            throw AppError.wrap(error, title: "The folder could not be read", suggestion: "Choose a folder you have access to.")
        }
        let found = names.filter { $0.hasSuffix("_manifest.toml") }.sorted()
        guard !found.isEmpty else {
            throw AppError(
                title: "No ReXGlue manifest was found",
                explanation: "\(folder.path) has no file whose name ends in _manifest.toml.",
                suggestion: "Choose the folder that rexglue init created."
            )
        }
        return found.map { folder.appending(path: $0) }
    }

    public static func read(_ url: URL) throws -> RexManifest {
        let text: String
        do {
            text = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw AppError.wrap(error, title: "The manifest could not be read", suggestion: "Check that \(url.path) is a UTF-8 text file.")
        }
        return parse(text, url: url)
    }

    public static func parse(_ text: String, url: URL) -> RexManifest {
        var manifest = RexManifest(url: url)
        var values: [String: String] = [:]
        var reported: Set<String> = []
        var table = ""
        var pending: Pending?

        func report(_ key: String, _ line: Int?, _ message: String) {
            reported.insert(key)
            manifest.issues.append(.init(line: line, key: key, message: message))
        }

        for (offset, rawLine) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let number = offset + 1
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if offset == 0, line.hasPrefix("\u{FEFF}") { line.removeFirst() }
            if pending != nil {
                if pending!.consume(line) { pending = nil }
                continue
            }
            if line.isEmpty || line.hasPrefix("#") { continue }

            if line.hasPrefix("[") {
                let header = stripComment(line)
                table = header.hasPrefix("[[") ? "[[" : header.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
                continue
            }
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = unquoteKey(line[..<equals].trimmingCharacters(in: .whitespaces))
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            let fullKey = table.isEmpty ? key : "\(table).\(key)"

            var start = Pending()
            if !start.consume(value) { pending = start }

            // `project = { name = "x" }` holds wanted values in a form this reader does not support.
            if table.isEmpty, key == "project" || key == "entrypoint" {
                for name in wanted.sorted() where name.hasPrefix(key + ".") {
                    report(name, number, "\(name) is written as an inline table, which this app cannot read.")
                }
                continue
            }
            guard wanted.contains(fullKey) else { continue }
            if let string = quotedString(value) {
                values[fullKey] = string
            } else {
                report(fullKey, number, "\(fullKey) is not a simple quoted string, so it was not read.")
            }
        }

        // ReXGlue uses the folder of the entrypoint when there is no game_root.
        for key in wanted.sorted() where key != "project.game_root" && values[key] == nil && !reported.contains(key) {
            report(key, nil, "The manifest has no \(key).")
        }
        manifest.name = values["project.name"]
        manifest.sdkVersion = values["project.sdk_version"]
        manifest.gameRoot = values["project.game_root"]
        manifest.entrypointPath = values["entrypoint.file_path"]
        return manifest
    }

    /// Follows a value over several lines, so that text inside it is not mistaken for a key or table.
    private struct Pending {
        private var depth = 0
        private var multiline: String?

        /// Returns true when the value is complete at the end of `line`.
        mutating func consume(_ line: String) -> Bool {
            var rest = Substring(line)
            var quote: Character?
            while let character = rest.first {
                if let delimiter = multiline {
                    if delimiter == "\"\"\"", character == "\\" { rest = rest.dropFirst(2); continue }
                    if rest.hasPrefix(delimiter) { multiline = nil; rest = rest.dropFirst(3) } else { rest = rest.dropFirst() }
                    continue
                }
                if let open = quote {
                    if open == "\"", character == "\\" { rest = rest.dropFirst(2); continue }
                    if character == open { quote = nil }
                } else if rest.hasPrefix("\"\"\"") || rest.hasPrefix("'''") {
                    multiline = String(rest.prefix(3))
                    rest = rest.dropFirst(3)
                    continue
                } else if character == "\"" || character == "'" {
                    quote = character
                } else if character == "#" {
                    break
                } else if character == "[" || character == "{" {
                    depth += 1
                } else if character == "]" || character == "}" {
                    depth -= 1
                }
                rest = rest.dropFirst()
            }
            return depth <= 0 && multiline == nil
        }
    }

    private static func stripComment(_ line: String) -> String {
        (line.split(separator: "#", maxSplits: 1).first.map(String.init) ?? "").trimmingCharacters(in: .whitespaces)
    }

    private static func unquoteKey(_ key: String) -> String {
        guard key.count >= 2, let first = key.first, first == key.last, first == "\"" || first == "'" else { return key }
        return String(key.dropFirst().dropLast())
    }

    private static func quotedString(_ value: String) -> String? {
        guard let quote = value.first, quote == "\"" || quote == "'",
              !value.hasPrefix("\"\"\""), !value.hasPrefix("'''") else { return nil }
        var result = ""
        var rest = value.dropFirst()
        while let character = rest.popFirst() {
            if character == quote {
                let tail = rest.trimmingCharacters(in: .whitespaces)
                return tail.isEmpty || tail.hasPrefix("#") ? result : nil
            }
            guard quote == "\"", character == "\\" else {
                result.append(character)
                continue
            }
            switch rest.popFirst() {
            case "\"": result.append("\"")
            case "\\": result.append("\\")
            case "n": result.append("\n")
            case "t": result.append("\t")
            case "r": result.append("\r")
            case "b": result.append("\u{8}")
            case "f": result.append("\u{C}")
            case "u": guard appendScalar(4) else { return nil }
            case "U": guard appendScalar(8) else { return nil }
            default: return nil
            }
        }
        return nil

        func appendScalar(_ digits: Int) -> Bool {
            let hex = rest.prefix(digits)
            guard hex.count == digits, let number = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(number) else { return false }
            result.unicodeScalars.append(scalar)
            rest = rest.dropFirst(digits)
            return true
        }
    }
}
