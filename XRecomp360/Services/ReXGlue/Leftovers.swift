import Foundation

/// What a project keeps although its finished `.pkg` holds it, and the app can make it again from the game.
public struct Leftovers: Sendable, Equatable {
    /// Files and folders that can go.
    public var items: [URL] = []
    /// Their size. Copies of a game folder can share their data with it, and then less space gets free.
    public var bytes: Int64 = 0
    /// Why files stay that could go otherwise.
    public var kept: String?
}

extension Recompiler {
    /// Looks for the unpacked game, folders of an earlier app id, and what a step that was interrupted left. It changes nothing.
    /// With `includingCode` it also looks for the generated code and the PS5 program of a finished game. The next build then takes as long as the first.
    /// Settings, hints, logs and packages are never in the list, and neither is a file that the app did not make.
    public func leftovers(of project: Project, includingCode: Bool = false) async throws -> Leftovers {
        let output = PS5Output(project), files = FileManager.default
        var found = Leftovers()
        // A link could lead to a place that is not the project's.
        guard Self.isFolder(output.root), PathValidator.canonicalPath(output.root) == PathValidator.canonicalPath(project.rexFolder) + "/" + output.root.lastPathComponent else { return found }
        func contents(_ folder: URL) throws -> [URL] { try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).sorted { $0.path < $1.path } }
        if Self.isFolder(output.packages) {
            found.items += try contents(output.packages).filter { $0.lastPathComponent.wholeMatch(of: /\.make-pkg\.[A-Za-z0-9]{6}/) != nil && Self.isFolder($0) }
        }
        var copies: [URL] = []
        let apps = try contents(output.root).filter { PS5Output.isAppID($0.lastPathComponent) && Self.isFolder($0) }
        for folder in try apps.flatMap(contents) where Self.isFolder(folder) {
            let name = folder.lastPathComponent
            if name.wholeMatch(of: /\.(game|disc[0-9]+)-unfinished/) != nil { found.items.append(folder) }
            if name.wholeMatch(of: /game|disc[0-9]+/) != nil { copies.append(folder) }
            // Copies of add-ons that a stop in the middle left. A file that the list does not name was not put there by the app.
            if name == "addons", try Set(files.contentsOfDirectory(atPath: folder.path)).subtracting([".DS_Store"]).isSubset(of: output.addOns.map(\.fileName)) { found.items.append(folder) }
        }
        let runs = try await store.runs(for: project.id, limit: 1_000)
        if !copies.isEmpty { found.kept = try await reasonToKeep(copies, project, output, runs) }
        if found.kept == nil, let package = runs.first(where: { $0.kind == .ps5Package }), package.outcome == .succeeded {
            found.items += copies
            // The program of an app id that the project no longer uses. The build replaces exactly these files too.
            for app in apps where app.lastPathComponent != output.appID && runs.contains(where: { $0.kind == .ps5Build && $0.outcome == .succeeded && $0.command.contains(" \(app.lastPathComponent) ") }) {
                found.items += try contents(app).filter { Self.programFiles.contains($0.lastPathComponent) }
            }
        }
        if includingCode { try await addCode(to: &found, project, output, runs) }
        if let source = project.gameSource {
            for item in found.items { for part in try output.parts(source) { try PathValidator.checkSeparate(item, role: "folder to remove", from: part.source.url) } }
        }
        found.bytes = found.items.reduce(0) { $0 + Self.size($1) }
        return found
    }

    /// What the build script and the last step write into the app folder, next to the game. The program itself comes first, because a project without it has none.
    private static let programFiles = ["eboot.bin", "names.bin", "sce_module", "sce_sys", "settings.txt"]

    /// The generated code and the PS5 program, when the last package was made from them and the app made every file in them.
    private func addCode(to found: inout Leftovers, _ project: Project, _ output: PS5Output, _ runs: [ToolRun]) async throws {
        // The code of an imported project came with it.
        guard project.origin == .created else { return }
        let files = FileManager.default, generated = project.rexFolder.appending(path: "generated", directoryHint: .isDirectory)
        var code: [URL] = []
        if Self.isFolder(generated), PathValidator.canonicalPath(generated) == PathValidator.canonicalPath(project.rexFolder) + "/generated" {
            for folder in try files.contentsOfDirectory(at: generated, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) where Self.isFolder(folder) {
                if folder.lastPathComponent.wholeMatch(of: /\..+-unfinished/) != nil { found.items.append(folder) }
                else if files.fileExists(atPath: folder.appending(path: Self.codeStamp).path) { code.append(folder) }
            }
        }
        let program = Self.isFolder(output.app) ? Self.programFiles.map { output.app.appending(path: $0) }.filter { files.fileExists(atPath: $0.path) } : []
        guard found.kept == nil, !code.isEmpty || !program.isEmpty else { return }
        found.kept = try await reasonNotFinished(project, output, runs)
        guard found.kept == nil, let package = runs.first(where: { $0.kind == .ps5Package }) else { return }
        if runs.contains(where: { [.codegen, .ps5Files, .ps5Build].contains($0.kind) && $0.startedAt > package.startedAt }) {
            found.kept = "The app worked on it again after the last .pkg."
            return
        }
        // A file that somebody changed or added has a time at which the app did not write there.
        func others(_ folder: URL, _ kinds: Set<RunKind>, only names: [String]? = nil) -> [String] {
            let times = runs.filter { kinds.contains($0.kind) }.compactMap { run in run.endedAt.map { run.startedAt.addingTimeInterval(-2)...max(run.startedAt, $0).addingTimeInterval(1) } }
            return Self.files(in: folder) { path, date in names?.contains(String(path.prefix { $0 != "/" })) != false && !times.contains { $0.contains(date) } }
        }
        // A build for the Mac can write the code too.
        let changed = code.flatMap { folder in others(folder, [.codegen, .configure, .build]).map { "generated/\(folder.lastPathComponent)/\($0)" } }
            + (program.isEmpty ? [] : others(output.app, [.ps5Build, .ps5Package], only: Self.programFiles).map { "\(output.appID)/\($0)" })
        if let first = changed.first {
            found.kept = "\(AutomaticPackager.count(changed.count, "file")) of its code or PS5 program changed after the app made them, such as \(first)."
            return
        }
        found.items += code + program
    }

    /// ReXGlue's list of the files it wrote.
    private static let codeStamp = "codegen.stamp"

    /// False after the code of a project was removed. An imported project can keep its code at another place, so there this does not look.
    public static func hasCode(_ project: Project) -> Bool {
        guard project.origin == .created else { return true }
        let generated = project.rexFolder.appending(path: "generated", directoryHint: .isDirectory), files = FileManager.default
        let folders = [generated] + ((try? files.contentsOfDirectory(at: generated, includingPropertiesForKeys: nil)) ?? []).filter { !$0.lastPathComponent.hasPrefix(".") }
        return folders.contains { folder in [codeStamp, "sources.cmake"].contains { files.fileExists(atPath: folder.appending(path: $0).path) } }
    }

    /// True when a build has code to work with.
    public func hasGeneratedCode(_ project: Project) async throws -> Bool {
        try await store.lastSuccessfulCodegen(for: project.id) != nil && Self.hasCode(project)
    }

    /// Removes what `leftovers` finds now, and returns that.
    @discardableResult
    public func removeLeftovers(of project: Project, includingCode: Bool = false) async throws -> Leftovers {
        try await exclusive(project) {
            try requireWritable(project)
            let found = try await leftovers(of: project, includingCode: includingCode), files = FileManager.default
            guard !found.items.isEmpty else { return found }
            for item in found.items {
                var item = item
                // Half of a game or of its code must never look like a whole one, so it loses its name first. An interrupted removal is found again by that name.
                if item.lastPathComponent.wholeMatch(of: /game|disc[0-9]+/) != nil || files.fileExists(atPath: item.appending(path: Self.codeStamp).path), !item.lastPathComponent.hasPrefix(".") {
                    let doomed = Self.unfinished(item)
                    if files.fileExists(atPath: doomed.path) { try files.removeItem(at: doomed) }
                    try files.moveItem(at: item, to: doomed)
                    item = doomed
                }
                if files.fileExists(atPath: item.path) { try files.removeItem(at: item) }
                // Only an empty folder goes, such as the one of an earlier app id.
                rmdir(item.deletingLastPathComponent().path)
            }
            try await store.addEvent("Removed leftover files, \(found.bytes.formatted(.byteCount(style: .file))).", level: .info, for: project.id)
            return found
        }
    }

    /// Cleans up after a package that was just made and checked. The package is ready whatever happens here, so a problem is only told.
    func tidy(_ project: Project) async -> AutomaticNote? {
        guard !Task.isCancelled else { return nil }
        do {
            let found = try await removeLeftovers(of: project)
            if let kept = found.kept { return AutomaticNote(.info, "The unpacked game files stay. \(kept)") }
            guard found.bytes > 0 else { return nil }
            return AutomaticNote(.info, "Removed the unpacked game files, \(found.bytes.formatted(.byteCount(style: .file))). The .pkg holds them, and the app unpacks them again when it needs them.")
        } catch {
            return AutomaticNote(.warning, "The unpacked game files could not be removed. \(AppError.wrap(error, title: "", suggestion: "").explanation)")
        }
    }

    /// The last step alone, from the page with the single steps. It unpacks the game first when an earlier package was followed by a clean-up.
    @discardableResult
    public func finishPackage(_ project: Project, sdk: SDKInstallation, kit: PS5Kit, onEvent: @escaping Handler) async throws -> ToolRun {
        let output = PS5Output(project)
        if output.hasProgram, let source = project.gameSource, try output.parts(source).contains(where: { PS5Output.executable(in: $0.folder) == nil }) {
            let unpacked = try await unpackForPS5(project, sdk: sdk, onEvent: onEvent)
            guard unpacked.outcome == .succeeded else { return unpacked }
        }
        let run = try await packageForPS5(project, sdk: sdk, kit: kit, onEvent: onEvent)
        if run.outcome == .succeeded, let note = await tidy(project) { onEvent(.line(OutputLine(.app, note.text))) }
        return run
    }

    /// `nil` when the last package was finished and checked, and the game is still there to make everything again.
    private func reasonNotFinished(_ project: Project, _ output: PS5Output, _ runs: [ToolRun]) async throws -> String? {
        guard let package = runs.first(where: { $0.kind == .ps5Package }), package.outcome == .succeeded else { return "The last .pkg was not finished and checked, or none was made yet." }
        guard let source = project.gameSource, case .unchanged = try await store.checkSource(project.id),
              try output.parts(source).allSatisfy({ (try? $0.source.url.checkResourceIsReachable()) == true }) else {
            return "Its disc image or game folder is missing or was changed, so the app could not make these files again."
        }
        return nil
    }

    /// `nil` when the last package was made from these files, and they can be made again.
    private func reasonToKeep(_ copies: [URL], _ project: Project, _ output: PS5Output, _ runs: [ToolRun]) async throws -> String? {
        if let reason = try await reasonNotFinished(project, output, runs) { return reason }
        guard let package = runs.first(where: { $0.kind == .ps5Package }) else { return nil }
        for copy in copies {
            let app = copy.deletingLastPathComponent().lastPathComponent
            // The part of the path that stays when the project is moved.
            let place = "\(output.root.lastPathComponent)/\(app)/\(Self.unfinished(copy).lastPathComponent)"
            guard let run = runs.first(where: { $0.kind == .ps5Files && $0.outcome == .succeeded && $0.command.contains(place) }), let end = run.endedAt else {
                return "The app has no record of unpacking \(app)/\(copy.lastPathComponent)."
            }
            guard end <= package.startedAt else { return "They were unpacked again after the last .pkg." }
            let changed = Self.files(in: copy) { $1 > end.addingTimeInterval(1) }
            if let first = changed.first {
                return "\(AutomaticPackager.count(changed.count, "file")) in \(app)/\(copy.lastPathComponent) changed after the app unpacked them, such as \(first)."
            }
        }
        return nil
    }

    /// A real folder, not a link to one.
    private static func isFolder(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory
    }

    /// The files whose last change fits. It goes by the time that no program can set, because a file that is copied into the folder keeps its other dates.
    /// A file that cannot be looked at counts as changed.
    private static func files(in folder: URL, where isChanged: (String, Date) -> Bool) -> [String] {
        guard let paths = try? FileManager.default.subpathsOfDirectory(atPath: folder.path) else { return [folder.lastPathComponent] }
        return paths.filter { path in
            guard (path as NSString).lastPathComponent != ".DS_Store" else { return false }
            var info = stat()
            guard lstat(folder.appending(path: path).path, &info) == 0 else { return true }
            guard info.st_mode & S_IFMT != S_IFDIR else { return false }
            return isChanged(path, Date(timeIntervalSince1970: Double(info.st_ctimespec.tv_sec) + Double(info.st_ctimespec.tv_nsec) / 1e9))
        }
    }
}
