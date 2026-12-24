import Foundation
import Testing
@testable import RecompStudioCore

/// Takes a game of the person running the tests from its image to a built program, with a hook. Nothing here is about one game.
///
/// `REAL_IMAGE` is the disc image or package, `REAL_FOLDER` a new folder for the project, and `REAL_PROFILE` an optional profile. The program is not started.
@Suite(.enabled(if: LiveSDK.isPresent && ProcessInfo.processInfo.environment["REAL_IMAGE"] != nil, "REAL_IMAGE is not set")) struct RealImageTests {
    @Test func fromImageToProgram() async throws {
        let environment = ProcessInfo.processInfo.environment
        let image = URL(filePath: try #require(environment["REAL_IMAGE"])), root = URL(filePath: try #require(environment["REAL_FOLDER"]), directoryHint: .isDirectory)
        try #require(!FileManager.default.fileExists(atPath: root.path), "The folder has to be new")
        let logger = AppLogger(folder: root.appending(path: "logs"))
        let store = ProjectStore(libraryURL: root.appending(path: "library.sqlite"), logger: logger) { root }
        let recompiler = Recompiler(store: store, logger: logger, tools: { ToolFinder() })
        let analyzer = GameAnalyzer(store: store, reader: ExecutableReader(cache: LiveSDK.helpers, logger: logger, tools: { ToolFinder() }), logger: logger)
        let clock = ContinuousClock()
        func timed<T>(_ title: String, _ work: () async throws -> T) async rethrows -> T {
            let start = clock.now, value = try await work()
            print("REAL \(title): \(clock.now - start)")
            return value
        }

        var draft = ProjectDraft(folder: root.appending(path: "project", directoryHint: .isDirectory))
        draft.displayName = "Real image"
        draft.rexName = "real"
        draft.gameSource = try GameSourceDetector.detect(image)
        draft.entrypointPath = "default.xex"
        let created = try await store.create(draft)
        try await recompiler.createProject(created, sdk: LiveSDK.sdk) { _ in }
        let project = try await store.load(created.id)
        try await timed("analyze") { try await analyzer.analyze(project, sdk: LiveSDK.sdk) }
        let module = try #require(try await store.releases(for: project.id).first?.modules.first), info = try #require(module.info)
        print("REAL \(info.path): \(info.sections.count) sections, \(info.imports.map { "\($0.functions.count) from \($0.library)" }), \(info.exports.count) exports, matching profiles \(analyzer.matchingProfiles(for: info).map(\.name))")
        if let path = environment["REAL_PROFILE"] {
            let proposal = try await analyzer.proposal(GameProfile.parse(Data(contentsOf: URL(filePath: path))), module: module, project: project)
            try await analyzer.apply(proposal, module: module, project: project)
        }

        func generate() async throws {
            let run = try await timed("generate") { try await recompiler.generate(project, sdk: LiveSDK.sdk) { _ in } }
            for problem in try await store.diagnostics(run: run.id, project: project.id).prefix(10) { print("REAL problem: \(problem.message) \(problem.address ?? "")") }
            try #require(run.outcome == .succeeded)
            try await timed("import") { try await analyzer.update(project, sdk: LiveSDK.sdk) }
        }
        func build() async throws {
            let run = try await timed("build") { try await recompiler.build(project, sdk: LiveSDK.sdk) { _ in } }
            for problem in try await store.diagnostics(run: run.id, project: project.id).prefix(10) { print("REAL problem: \(problem.message) \(problem.file ?? ""):\(problem.line ?? 0)") }
            try #require(run.outcome == .succeeded)
        }
        func snapshot() async throws -> AnalysisSnapshot {
            let result = try await timed("snapshot") { try await analyzer.snapshot(project) }
            let rows = result.entries[module.id] ?? []
            print("REAL \(rows.count) functions, codegen counted \(result.modules[0].functions?.reported ?? -1): " + FunctionStatus.allCases.map { status in "\(status.title) \(rows.count { $0.statuses.contains(status) })" }.joined(separator: ", "))
            return result
        }
        try await generate()
        var state = try await snapshot()
        let summary = try #require(state.modules[0].functions), rows = try #require(state.entries[module.id])
        #expect(summary.count == rows.count && summary.count == summary.reported && rows.count > 1_000)
        #expect(rows.allSatisfy { $0.function.file != nil && $0.function.instructions ?? 0 > 0 }, "Every function has a body")
        for category in state.categories { print("REAL \(category.category.title): \(category.status.title), \(category.imports.count) imported, \(category.missing.count) missing") }

        try await analyzer.createHook(.around, for: rows[rows.count / 2].function, name: "TestHook", module: module, project: project)
        try await generate()
        try await build()
        state = try await snapshot()
        let hooked = try #require(state.entries[module.id]?.first { $0.function.name == "TestHook" })
        #expect(hooked.statuses.isSuperset(of: [.implemented, .compiled]) && !hooked.statuses.contains(.tested))
        for kind in ReportKind.allCases {
            for format in ReportFormat.allCases {
                let text = ReportWriter.write(kind, as: format, state.report)
                try text.write(to: root.appending(path: "\(kind.rawValue).\(format.fileExtension)"), atomically: true, encoding: .utf8)
                #expect(!text.contains(root.path))
            }
        }
        #expect(try await store.checkSource(project.id) == .unchanged(try #require(try await store.checkSource(project.id).recorded)))
    }
}

private extension SourceStatus {
    var recorded: SourceFile? { if case .unchanged(let file) = self { file } else { nil } }
}
