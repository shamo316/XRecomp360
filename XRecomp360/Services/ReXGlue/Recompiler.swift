import Foundation

/// Runs ReXGlue and CMake for a project, one step at a time, and records every run.
public actor Recompiler {
    public typealias Handler = @Sendable (RunEvent) -> Void

    let store: any ProjectStoring
    private let logger: AppLogger
    let tools: @Sendable () -> ToolFinder
    /// Reads the game's own pictures for the PS5 library. Without it the picture is only the name.
    let reader: ExecutableReader?
    private var busy: Set<UUID> = []
    var cleaning: Task<Void, Never>?

    public init(store: any ProjectStoring, logger: AppLogger, reader: ExecutableReader? = nil, tools: @escaping @Sendable () -> ToolFinder) {
        self.store = store
        self.logger = logger
        self.reader = reader
        self.tools = tools
    }

    // MARK: Project files

    /// The manifest of a project, or `nil` when `rexglue init` has not run yet.
    public nonisolated static func manifest(of project: Project) throws -> URL? {
        guard FileManager.default.fileExists(atPath: project.rexFolder.path) else { return nil }
        let own = project.rexFolder.appending(path: "\(project.rexName)_manifest.toml")
        if FileManager.default.fileExists(atPath: own.path) { return own }
        let names = try FileManager.default.contentsOfDirectory(atPath: project.rexFolder.path).filter { $0.hasSuffix("_manifest.toml") }
        guard names.count < 2 else {
            throw AppError(title: "The project has several manifests", explanation: names.sorted().joined(separator: ", "), suggestion: "Keep one of them in \(project.rexFolder.path), or give the project the ReXGlue name of the one to use.")
        }
        return names.first.map { project.rexFolder.appending(path: $0) }
    }

    /// Runs `rexglue init` and points the manifest at the game. `replacing` allows ReXGlue to write its CMake files
    /// and manifest again. It never replaces files in `src`.
    @discardableResult
    public func createProject(_ project: Project, sdk: SDKInstallation, replacing: Bool = false, onEvent: @escaping Handler) async throws -> ToolRun {
        try await exclusive(project) {
            guard project.origin == .created else {
                throw AppError(title: "An imported project already has its files", explanation: "They are in \(project.rexFolder.path).", suggestion: "Generate code instead.")
            }
            try requireGame(project)
            try await requireUnchangedSource(project)
            let project = try await pin(project, to: sdk)
            try createFolder(project.rexFolder)
            var arguments = replacing ? ["--force"] : []
            arguments += ["init", "--project-name", project.rexName, "--project-root", project.rexFolder.path]
            let command = ToolCommand(sdk.tool, arguments, folder: project.rexFolder, environment: tools().environment)
            return try await run(.createProject, command, project: project, sdk: sdk, parser: ReXGlueOutputParser(sdkVersion: sdk.version), onEvent: onEvent) { run, _, recorder in
                guard let manifest = try Self.manifest(of: project) else {
                    throw AppError(title: "ReXGlue wrote no manifest", explanation: "There is none in \(project.rexFolder.path).", suggestion: "Read the output for the reason.")
                }
                if try Self.pointAtGame(project, manifest: manifest) { recorder("Set the game paths in \(manifest.lastPathComponent).") }
                // A manifest that was written again gets its modules, releases and hints with the next codegen.
                run.summary = "Created \(manifest.lastPathComponent)"
            }
        }
    }

    /// Makes the manifest name the game of the project. Returns false when it already did.
    static func pointAtGame(_ project: Project, manifest url: URL) throws -> Bool {
        guard let (root, entrypoint) = gamePaths(project), !names(try RexManifestReader.read(url), root: root, entrypoint: entrypoint, project: project) else { return false }
        let text = try String(contentsOf: url, encoding: .utf8)
        try RexManifestEditor.settingGame(in: text, gameRoot: root, entrypoint: entrypoint).write(to: url, atomically: true, encoding: .utf8)
        return true
    }

    /// `file_path` is a path inside a package or disc image, and otherwise the path of the file.
    private static func gamePaths(_ project: Project) -> (root: String, entrypoint: String)? {
        guard let game = project.gameSource, let path = project.entrypointPath else { return nil }
        return (game.url.path, game.kind == .folder ? game.url.appending(path: path).path : path)
    }

    private static func names(_ manifest: RexManifest, root: String, entrypoint: String, project: Project) -> Bool {
        func same(_ path: String?, _ other: String) -> Bool {
            path.map { PathValidator.canonicalPath(manifest.resolve($0)) } == PathValidator.canonicalPath(URL(filePath: other))
        }
        if project.gameSource?.kind != .folder { return same(manifest.gameRoot, root) && manifest.entrypointPath == entrypoint }
        // Without game_root, ReXGlue uses the folder of the executable.
        return same(manifest.entrypointPath, entrypoint)
            && (manifest.gameRoot.map { same($0, root) } ?? (PathValidator.canonicalPath(URL(filePath: entrypoint).deletingLastPathComponent()) == PathValidator.canonicalPath(URL(filePath: root))))
    }

    /// Brings the manifest and the config files up to date with the project, and says what changed.
    private func readyManifest(_ project: Project) async throws -> (url: URL, changes: [String]) {
        guard let manifest = try Self.manifest(of: project) else {
            throw AppError(title: "The project has no ReXGlue files yet", explanation: "There is no manifest in \(project.rexFolder.path).", suggestion: "Create the project files first.")
        }
        guard project.origin == .importedReXGlue else {
            let releases = try await store.releases(for: project.id)
            var changes: [String] = [], hints: [Int64: [FunctionHint]] = [:]
            for module in releases.flatMap(\.modules) { hints[module.id] = try await store.hints(module: module.id, for: project.id) }
            if try !ProjectFiles.isForReleases(manifest, releases), try Self.pointAtGame(project, manifest: manifest) { changes.append("Set the game paths in \(manifest.lastPathComponent).") }
            return (manifest, changes + (try ProjectFiles.update(project, manifest: manifest, releases: releases, hints: hints)))
        }
        guard let (root, entrypoint) = Self.gamePaths(project), Self.names(try RexManifestReader.read(manifest), root: root, entrypoint: entrypoint, project: project) else {
            throw AppError(
                title: "The manifest names another game",
                explanation: "The game paths in \(manifest.path) are not the ones of this project. XRecomp360 does not edit an imported manifest.",
                suggestion: "Change the manifest, or choose the same game in this project."
            )
        }
        return (manifest, [])
    }

    // MARK: Code generation

    /// Runs codegen. `force` writes code although validation failed. Such a run is recorded as forced, never as a plain success.
    @discardableResult
    public func generate(_ project: Project, sdk: SDKInstallation, force: Bool = false, ignoringStamp: Bool = false, onEvent: @escaping Handler) async throws -> ToolRun {
        try await exclusive(project) {
            try requireWritable(project)
            try requireGame(project)
            try await requireUnchangedSource(project)
            let (manifest, notes) = try await readyManifest(project)
            let project = try await pin(project, to: sdk)
            // After a forced run, ReXGlue calls the code up to date and does not repeat the errors. So it has to look again.
            let wasForced = try await store.lastSuccessfulCodegen(for: project.id)?.isForced ?? false
            var arguments = force ? ["--force"] : []
            arguments += ["codegen"] + (ignoringStamp || force || wasForced ? ["--ignore-stamp"] : []) + [manifest.lastPathComponent]
            let command = ToolCommand(sdk.tool, arguments, folder: project.rexFolder, environment: tools().environment)
            return try await run(.codegen, command, project: project, sdk: sdk, parser: ReXGlueOutputParser(sdkVersion: sdk.version), notes: notes, onEvent: onEvent) { run, parser, _ in
                // Forced, but without errors, is the same as a normal run.
                run.isForced = force && (parser.diagnostics.contains { $0.severity == .error } || !ReXGlueOutputParser.knows(version: sdk.version))
                run.generatedBytes = Self.generatedSize(in: project.rexFolder)
            }
        }
    }

    /// The size of the files that ReXGlue lists as its own output. `nil` when it left no such list.
    static func generatedSize(in folder: URL) -> Int64? {
        struct Stamp: Decodable { var outputs: [String] }
        let generated = folder.appending(path: "generated", directoryHint: .isDirectory)
        var total: Int64 = 0, found = false
        for name in (try? FileManager.default.contentsOfDirectory(atPath: generated.path)) ?? [] {
            let part = generated.appending(path: name, directoryHint: .isDirectory)
            guard let data = try? Data(contentsOf: part.appending(path: "codegen.stamp")), let stamp = try? JSONDecoder().decode(Stamp.self, from: data) else { continue }
            found = true
            for output in stamp.outputs {
                total += ((try? FileManager.default.attributesOfItem(atPath: part.appending(path: output).path))?[.size] as? NSNumber)?.int64Value ?? 0
            }
        }
        return found ? total : nil
    }

    static let codeIsGone = AppError(title: "The generated code is not there", explanation: "It was removed, for example by Clean Up in Settings.", suggestion: "Choose Make .pkg, which makes everything again, or generate the code on the Recompiler page.")

    // MARK: Build

    /// Configures and builds. The build starts only when configuring worked. The result is the last run.
    @discardableResult
    public func build(_ project: Project, sdk: SDKInstallation, clean: Bool = false, onEvent: @escaping Handler) async throws -> ToolRun {
        try await exclusive(project) {
            try requireWritable(project)
            try requireGame(project)
            let finder = tools()
            let missing = await [finder.report(.cmake), finder.report(.ninja), finder.report(.compiler)].filter { !$0.isReady }
            guard missing.isEmpty, let cmake = finder.locate("cmake"), let ninja = finder.locate("ninja") else {
                throw AppError(title: "Build tools are not ready", explanation: "Check \(missing.map(\.tool.title).joined(separator: ", ")).", suggestion: missing.map(\.tool.installHint).joined(separator: " "))
            }
            try await requireUnchangedSource(project)
            let (_, notes) = try await readyManifest(project)
            let project = try await pin(project, to: sdk)
            guard let codegen = try await store.lastSuccessfulCodegen(for: project.id) else {
                throw AppError(title: "There is no generated code yet", explanation: "Code generation has not succeeded for this project in XRecomp360.", suggestion: "Generate code first.")
            }
            guard Self.hasCode(project) else { throw Self.codeIsGone }
            let preset = SDKCatalog.preset
            let cache = project.rexFolder.appending(path: "out/build/\(preset)/CMakeCache.txt")
            var arguments = ["--preset", preset, "-DCMAKE_PREFIX_PATH=\(sdk.folder.path)", "-Drexglue_DIR=\(sdk.cmakeFolder.path)", "-DCMAKE_MAKE_PROGRAM=\(ninja.path)"]
            // CMake refuses a build folder that was made at another place.
            if let home = Self.cacheValue("CMAKE_HOME_DIRECTORY", in: cache), PathValidator.canonicalPath(URL(filePath: home)) != PathValidator.canonicalPath(project.rexFolder) {
                arguments.insert("--fresh", at: 0)
            }
            let configure = ToolCommand(cmake, arguments, folder: project.rexFolder, environment: finder.environment)
            let configured = try await run(.configure, configure, project: project, sdk: sdk, parser: BuildOutputParser(), notes: notes, onEvent: onEvent) { run, _, _ in
                let used = Self.cacheValue("rexglue_DIR", in: cache)
                guard let used, PathValidator.canonicalPath(URL(filePath: used)) == PathValidator.canonicalPath(sdk.cmakeFolder) else {
                    throw AppError(title: "CMake did not use the chosen SDK", explanation: "It used \(used ?? "no ReXGlue SDK") instead of \(sdk.cmakeFolder.path).", suggestion: "Read the output of the configure step.")
                }
                run.summary = "Configured with \(sdk.label)"
            }
            guard configured.outcome == .succeeded else { return configured }
            try Task.checkCancellation()
            arguments = ["--build", "--preset", "\(preset)-\(project.buildConfiguration.presetSuffix)"]
            if let jobs = project.buildJobs { arguments += ["--parallel", String(jobs)] }
            if clean { arguments.append("--clean-first") }
            let build = ToolCommand(cmake, arguments, folder: project.rexFolder, environment: finder.environment)
            return try await run(.build, build, project: project, sdk: sdk, isForced: codegen.isForced, parser: BuildOutputParser(), onEvent: onEvent)
        }
    }

    /// The program of a build, when it is there.
    public nonisolated static func program(of project: Project) -> URL? {
        let folder = project.rexFolder.appending(path: "out/build/\(SDKCatalog.preset)/\(project.buildConfiguration.rawValue)")
        let name = (try? manifest(of: project)).flatMap { $0 }.flatMap { try? RexManifestReader.read($0).name } ?? project.rexName
        let program = folder.appending(path: name)
        return FileManager.default.isExecutableFile(atPath: program.path) ? program : nil
    }

    static func cacheValue(_ key: String, in cache: URL) -> String? {
        guard let text = try? String(contentsOf: cache, encoding: .utf8) else { return nil }
        return text.split(separator: "\n").first { $0.hasPrefix(key + ":") }.flatMap { line in line.firstIndex(of: "=").map { String(line[line.index(after: $0)...]) } }
    }

    // MARK: Checks

    func exclusive<T: Sendable>(_ project: Project, _ work: () async throws -> T) async throws -> T {
        guard busy.insert(project.id).inserted else {
            throw AppError(title: "A tool is already running", explanation: "“\(project.displayName)” can run one step at a time.", suggestion: "Wait for it to end, or cancel it.")
        }
        defer { busy.remove(project.id) }
        do {
            return try await work()
        } catch let error as AppError {
            logger.error("Recompiler", "\(error.title). \(error.explanation)")
            throw error
        }
    }

    func requireWritable(_ project: Project) throws {
        guard project.origin == .created || project.allowsImportWrites else {
            throw AppError(
                title: "The imported project is read only",
                explanation: "ReXGlue would write generated code and builds into \(project.rexFolder.path).",
                suggestion: "Allow this on the Recompiler page, or work on a copy of that folder."
            )
        }
    }

    func requireGame(_ project: Project) throws {
        guard let game = project.gameSource, project.entrypointPath != nil else {
            throw AppError(title: "No game is chosen", explanation: "ReXGlue needs an Xbox 360 executable to read.", suggestion: "Choose the game and its executable on the Dashboard.")
        }
        try PathValidator.checkSeparate(project.rexFolder, role: "ReXGlue project folder", from: game.url)
        try PathValidator.checkSeparate(project.runLogFolder, role: "log folder", from: game.url)
    }

    func requireUnchangedSource(_ project: Project) async throws {
        if let problem = Self.problem(try await store.checkSource(project.id)) {
            throw AppError(title: "The game file needs your attention", explanation: problem, suggestion: "See the Dashboard, where you can choose the file again or accept the change.")
        }
    }

    private static func problem(_ status: SourceStatus) -> String? {
        switch status {
        case .unchanged: nil
        case .notChosen: "No game file is recorded."
        case .missing(let url): "\(url.path) was not found."
        case .unreadable(let url, let reason): "\(url.path) could not be read. \(reason)"
        case .changed(let recorded, _): "\(recorded.url.path) changed since it was recorded."
        }
    }

    /// Records the SDK in the project the first time, and after the person agreed to use another one.
    func pin(_ project: Project, to sdk: SDKInstallation) async throws -> Project {
        guard project.sdkVersion != sdk.version || (sdk.commit != nil && project.sdkCommit != sdk.commit) else { return project }
        var changed = project
        changed.sdkVersion = sdk.version
        changed.sdkCommit = sdk.commit
        return try await store.save(changed)
    }

    func createFolder(_ folder: URL) throws {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw AppError.wrap(error, title: "The output folder could not be created", suggestion: "Check that you can write to \(folder.deletingLastPathComponent().path).")
        }
    }

    // MARK: Running

    /// Runs one tool. `check` runs only after exit code 0, and turns the run into a failure when it throws.
    func run<Parser: OutputParser>(
        _ kind: RunKind, _ command: ToolCommand, project: Project, sdk: SDKInstallation, isForced: Bool = false, parser: Parser, notes: [String] = [],
        onEvent: @escaping Handler, check: (inout ToolRun, Parser, (String) -> Void) throws -> Void = { _, _, _ in }
    ) async throws -> ToolRun {
        try Task.checkCancellation()
        var run = ToolRun(
            kind: kind, command: command.display, folder: command.folder, sdkVersion: sdk.version, sdkCommit: sdk.commit,
            configuration: kind == .build ? project.buildConfiguration : nil, isForced: isForced
        )
        let stamp = Timestamp.string(from: run.startedAt).filter { $0.isNumber || $0 == "T" }
        let logFile = project.runLogFolder.appending(path: "\(stamp)-\(kind.rawValue)-\(run.id.uuidString.prefix(4)).log")
        run.logFile = logFile
        let recorder = try RunRecorder(parser: parser, logFile: logFile, onEvent: onEvent)
        defer { recorder.close() }
        try await store.saveRun(run, diagnostics: [], for: project.id)
        onEvent(.started(run))
        recorder.note("\(kind.title) with \(sdk.label)")
        recorder.note("Folder: \(command.folder.path)")
        notes.forEach(recorder.note)
        recorder.note("$ \(command.display)")
        logger.info("Recompiler", "\(kind.title): \(command.display)")

        var extra: [Diagnostic] = []
        do {
            let result = try await ProcessRunner.run(command) { recorder.read($0) }
            run.exitCode = Int(result.status)
            run.outcome = result.wasCancelled ? .cancelled : result.succeeded ? .succeeded : .failed
            if result.wasCancelled { run.exitCode = nil }
            if result.endedBySignal, !result.wasCancelled {
                run.exitCode = nil
                extra.append(Diagnostic(.error, "\(command.executable.lastPathComponent) was stopped by signal \(result.status)."))
            }
        } catch is CancellationError {
            run.outcome = .cancelled
        } catch {
            run.outcome = .failed
            let problem = AppError.wrap(error, title: "The tool could not run", suggestion: "")
            extra.append(Diagnostic(.error, "\(problem.title). \(problem.explanation)"))
        }

        let (read, writeProblem) = recorder.finish { parser in
            if var build = parser as? BuildOutputParser {
                build.finish()
                parser = build as! Parser
            }
        }
        run.summary = read.summary
        run.image = read.image
        if run.outcome == .succeeded {
            do { try check(&run, read) { recorder.note($0) } } catch {
                run.outcome = .failed
                let problem = AppError.wrap(error, title: "The result could not be checked", suggestion: "")
                extra.append(Diagnostic(.error, "\(problem.title). \(problem.explanation)"))
            }
        }
        // A script of the PS5 steps says in its last line why it stopped.
        if run.outcome == .failed, let last = (read as? PS5OutputParser)?.lastLine, !(read.diagnostics + extra).contains(where: { $0.severity == .error }) {
            extra.append(Diagnostic(.error, last))
        }
        if let writeProblem { extra.append(Diagnostic(.warning, "The log file is not complete: \(writeProblem)")) }

        // A cancelled task would skip these steps, so they run in a task of their own.
        let store = self.store
        let status = await Task { try await store.checkSource(project.id) }.result
        switch status {
        case .success(let status):
            if let problem = Self.problem(status) { extra.append(Diagnostic(.error, "The game file is not as it was before this run. \(problem)")) }
        case .failure(let error):
            extra.append(Diagnostic(.warning, "The game file could not be checked after this run. \(error.localizedDescription)"))
        }

        let diagnostics = read.diagnostics + extra
        run.errorCount = diagnostics.count { $0.severity == .error }
        run.warningCount = diagnostics.count { $0.severity == .warning }
        run.endedAt = Timestamp.now()
        let message = "\(kind.title): \(run.outcomeTitle)" + (run.exitCode.map { ", exit code \($0)" } ?? "") + (run.summary.map { ". \($0)" } ?? "")
        recorder.note(message)
        let finished = run
        let level: LogLevel = run.isCleanSuccess ? .info : run.outcome == .failed ? .error : .warning
        try await Task {
            try await store.saveRun(finished, diagnostics: diagnostics, for: project.id)
            try await store.addEvent(message, level: level, for: project.id)
        }.value
        logger.log(level, "Recompiler", "\(project.displayName): \(message)")
        onEvent(.finished(run, diagnostics))
        return run
    }
}
