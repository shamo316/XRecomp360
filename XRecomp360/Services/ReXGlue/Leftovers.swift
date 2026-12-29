import Foundation

/// What a project keeps although its finished `.pkg` holds it, and the app can make it again from the game.
public struct Leftovers: Sendable, Equatable {
    /// Files and folders that can go.
    public var items: [URL] = []
    /// Their size. Copies of a game folder can share their data with it, and then less space gets free.
    public var bytes: Int64 = 0
    /// Why unpacked game files stay.
    public var kept: String?
}

extension Recompiler {
    /// Looks for the unpacked game, folders of an earlier app id, and what a step that was interrupted left. It changes nothing.
    /// The PS5 program, the generated code, settings and packages are never in the list, and neither is a file that somebody added to the unpacked game.
    public func leftovers(of project: Project) async throws -> Leftovers {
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
                found.items += try contents(app).filter { ["eboot.bin", "sce_sys", "sce_module", "names.bin", "settings.txt"].contains($0.lastPathComponent) }
            }
        }
        if let source = project.gameSource {
            for item in found.items { for part in try output.parts(source) { try PathValidator.checkSeparate(item, role: "folder to remove", from: part.source.url) } }
        }
        found.bytes = found.items.reduce(0) { $0 + Self.size($1) }
        return found
    }

    /// Removes what `leftovers` finds now, and returns that.
    @discardableResult
    public func removeLeftovers(of project: Project) async throws -> Leftovers {
        try await exclusive(project) {
            try requireWritable(project)
            let found = try await leftovers(of: project), files = FileManager.default
            guard !found.items.isEmpty else { return found }
            for item in found.items {
                var item = item
                // Half of a game must never look like a whole one, so it loses its name first. An interrupted removal is found again by that name.
                if item.lastPathComponent.wholeMatch(of: /game|disc[0-9]+/) != nil {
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

    /// `nil` when the last package was made from these files, and they can be made again.
    private func reasonToKeep(_ copies: [URL], _ project: Project, _ output: PS5Output, _ runs: [ToolRun]) async throws -> String? {
        guard let package = runs.first(where: { $0.kind == .ps5Package }), package.outcome == .succeeded else { return "No .pkg was made from them and checked." }
        guard let source = project.gameSource, case .unchanged = try await store.checkSource(project.id),
              try output.parts(source).allSatisfy({ try $0.source.url.checkResourceIsReachable() }) else {
            return "The game they came from is missing or was changed, so the app could not make them again."
        }
        for copy in copies {
            let app = copy.deletingLastPathComponent().lastPathComponent
            // The part of the path that stays when the project is moved.
            let place = "\(output.root.lastPathComponent)/\(app)/\(Self.unfinished(copy).lastPathComponent)"
            guard let run = runs.first(where: { $0.kind == .ps5Files && $0.outcome == .succeeded && $0.command.contains(place) }), let end = run.endedAt else {
                return "The app has no record of unpacking \(app)/\(copy.lastPathComponent)."
            }
            guard end <= package.startedAt else { return "They were unpacked again after the last .pkg." }
            let changed = Self.files(in: copy, changedAfter: end.addingTimeInterval(1))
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

    /// Goes by the time that no program can set, because a file that is copied into the folder keeps its other dates. A file that cannot be looked at counts as changed.
    private static func files(in folder: URL, changedAfter date: Date) -> [String] {
        guard let paths = try? FileManager.default.subpathsOfDirectory(atPath: folder.path) else { return [folder.lastPathComponent] }
        return paths.filter { path in
            guard (path as NSString).lastPathComponent != ".DS_Store" else { return false }
            var info = stat()
            guard lstat(folder.appending(path: path).path, &info) == 0 else { return true }
            guard info.st_mode & S_IFMT != S_IFDIR else { return false }
            return Double(info.st_ctimespec.tv_sec) + Double(info.st_ctimespec.tv_nsec) / 1e9 > date.timeIntervalSince1970
        }
    }
}
