import Foundation

/// Writes what XRecomp360 knows into the ReXGlue files of a project it created: the releases and modules in the
/// manifest, and names and function starts in `config`. Imported projects are never edited.
enum ProjectFiles {
    static let configFolder = "config"

    /// The config file of a module, relative to the project.
    static func configPath(_ release: GameRelease, _ module: GameModule, several: Bool) -> String {
        "\(configFolder)/\(several ? release.name : module.name).toml"
    }

    /// The folder codegen writes a module to, relative to the project.
    static func generatedPath(_ release: GameRelease, _ module: GameModule, several: Bool) -> String {
        "generated/\(several ? release.name : module.name)"
    }

    /// The manifest has one of two forms. It keeps the form for several releases when all but one are removed, which ReXGlue accepts.
    static func isForReleases(_ manifest: URL, _ releases: [GameRelease]) throws -> Bool {
        if releases.count > 1 { return true }
        return try String(contentsOf: manifest, encoding: .utf8).contains("[variant.")
    }

    /// Brings the files up to date and says what changed.
    static func update(_ project: Project, manifest url: URL, releases: [GameRelease], hints: [Int64: [FunctionHint]]) throws -> [String] {
        var changes: [String] = []
        let several = try isForReleases(url, releases)
        let old = try String(contentsOf: url, encoding: .utf8)
        var text = old
        if several {
            text = try RexManifestEditor.settingReleases(in: text, releases: try releases.map { release in
                guard let source = release.source, let entrypoint = release.entrypointPath, let module = release.modules.first else {
                    throw AppError(title: "A release has no game files", explanation: "“\(release.name)” is not complete.", suggestion: "Remove the release and add it again.")
                }
                let paths = gamePaths(source, entrypoint)
                return .init(name: release.name, gameRoot: paths.root, entrypoint: paths.file, include: configPath(release, module, several: true))
            })
        } else if let release = releases.first {
            let tables = release.modules.count > 1 ? FunctionTables.places(for: release.modules) : [:]
            if release.modules.count > 1 || old.contains("function_table_base"), let main = release.modules.first { text = try RexManifestEditor.settingTable(in: text, tables[main.id]) }
            for module in release.modules {
                let include = hasContents(module, hints) || FileManager.default.fileExists(atPath: project.rexFolder.appending(path: configPath(release, module, several: false)).path)
                    ? configPath(release, module, several: false) : nil
                if let guest = module.guestPath, let path = module.filePath, let source = release.source {
                    text = try RexManifestEditor.settingModule(in: text, name: module.name, guestPath: guest, file: gamePaths(source, path).file, include: include, table: tables[module.id])
                } else if let include {
                    text = try RexManifestEditor.settingInclude(in: text, include)
                }
            }
            text = RexManifestEditor.removingModules(in: text, except: release.modules.compactMap(\.guestPath))
        }
        if several { changes += try prepareForReleases(project, manifest: url) }
        for release in releases {
            for module in release.modules {
                let file = project.rexFolder.appending(path: configPath(release, module, several: several))
                let wanted = config(hints[module.id] ?? [], replacing: module.info?.fiberFunctions ?? [:], jumps: module.info?.jumpFunctions ?? [:])
                let present = try? String(contentsOf: file, encoding: .utf8)
                guard present != wanted, present != nil || several || hasContents(module, hints) else { continue }
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try wanted.write(to: file, atomically: true, encoding: .utf8)
                changes.append("Wrote \(hints[module.id]?.count ?? 0) function hints to \(configPath(release, module, several: several)).")
            }
        }
        if text != old {
            try text.write(to: url, atomically: true, encoding: .utf8)
            changes.append("Updated \(url.lastPathComponent).")
        }
        return changes
    }

    /// `file_path` is a path inside a package or disc image, and otherwise the path of the file.
    static func gamePaths(_ source: GameSource, _ path: String) -> (root: String, file: String) {
        (source.url.path, source.kind == .folder ? source.url.appending(path: path).path : path)
    }

    private static func hasContents(_ module: GameModule, _ hints: [Int64: [FunctionHint]]) -> Bool {
        hints[module.id]?.isEmpty == false || module.info?.fiberFunctions?.isEmpty == false || module.info?.jumpFunctions?.isEmpty == false
    }

    /// The `[functions]` table that ReXGlue includes, and the functions of the game that ReXGlue has its own versions of.
    static func config(_ hints: [FunctionHint], replacing own: [String: UInt32] = [:], jumps: [String: UInt32] = [:]) -> String {
        var lines = [
            "# Written by XRecomp360 from the hints on the Game Analyzer page. Changes here are overwritten.",
            "# Put your own entries into another file and add it to includes in the manifest.", "",
        ]
        if !jumps.isEmpty {
            lines += ["# The game leaves several functions at once with these, for example after an error in a picture. ReXGlue must know both."]
            lines += jumps.sorted { $0.key < $1.key }.map { "\($0.key)_address = \($0.value.hexAddress)" } + [""]
        }
        lines.append("[functions]")
        for hint in hints.sorted(by: { $0.address < $1.address }) {
            var keys: [String] = []
            if let name = hint.name { keys.append("name = \(RexManifestEditor.quoted(name))") }
            if let size = hint.size { keys.append(String(format: "size = 0x%X", size)) }
            let note = (hint.reason + (hint.profile.map { " (profile \($0))" } ?? "")).split(whereSeparator: { $0.isNewline || $0.asciiValue.map { $0 < 0x20 || $0 == 0x7F } == true }).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !note.isEmpty { lines.append("# \(note)") }
            lines.append("\(hint.address.hexAddress) = {\(keys.isEmpty ? "" : " " + keys.joined(separator: ", ") + " ")}")
        }
        if !own.isEmpty {
            lines += ["", "# The game changes between fibers. Its own functions for that change the stack, which recompiled code cannot do.", "[shim]"]
            lines += own.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value.hexAddress)" }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The build files that `rexglue init` writes are for one release. ReXGlue's guide for variants changes these four places.
    private static func prepareForReleases(_ project: Project, manifest: URL) throws -> [String] {
        let name = project.rexName
        let edits: [(file: String, from: String, to: String)] = [
            ("CMakeLists.txt", "OUTPUT_DIR generated/default)", "OUTPUT_DIR generated)"),
            ("src/main.cpp", "\"generated/default/\(name)_init.h\"", "\"generated/\(name)_init.h\""),
            ("src/main.cpp", "GetRecompiledModule()", "GetRecompiledModules()"),
            ("src/\(name)_hooks.cpp", "\"generated/default/\(name)_funcs.h\"", "\"generated/\(name)_funcs.h\""),
        ]
        var texts: [String: String] = [:]
        for edit in edits {
            let url = project.rexFolder.appending(path: edit.file)
            guard let text = try texts[edit.file] ?? (FileManager.default.fileExists(atPath: url.path) ? String(contentsOf: url, encoding: .utf8) : nil) else { continue }
            if text.contains(edit.from) {
                texts[edit.file] = text.replacingOccurrences(of: edit.from, with: edit.to)
            } else if !text.contains(edit.to), !edit.file.hasSuffix("_hooks.cpp") {
                throw AppError(
                    title: "The project files could not be prepared for several releases",
                    explanation: "\(edit.file) is not in the form that ReXGlue writes, so XRecomp360 left it as it is.",
                    suggestion: "Change “\(edit.from)” to “\(edit.to)” in \(url.path) yourself, and try again."
                )
            }
        }
        guard !texts.isEmpty else { return [] }
        let backup = project.folder.appending(path: "backups/\(Timestamp.string(from: .now).filter { $0.isNumber || $0 == "T" })", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        for file in [manifest.lastPathComponent] + texts.keys.sorted() {
            try FileManager.default.copyItem(at: project.rexFolder.appending(path: file), to: backup.appending(path: (file as NSString).lastPathComponent))
        }
        for (file, text) in texts { try text.write(to: project.rexFolder.appending(path: file), atomically: true, encoding: .utf8) }
        return ["Prepared \(texts.keys.sorted().joined(separator: " and ")) for several releases. The earlier files are in \(backup.path)."]
    }
}
