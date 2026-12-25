import Foundation
import Testing
@testable import RecompStudioCore

/// Made-up projects as earlier versions left them, with the runs in their history.
@Suite struct LeftoversTests {
    let sandbox: Sandbox
    let store: ProjectStore
    let recompiler: Recompiler
    let files = FileManager.default

    init() throws {
        sandbox = try Sandbox()
        store = sandbox.store()
        recompiler = Recompiler(store: store, logger: AppLogger(folder: sandbox.url("logs")), tools: { ToolFinder() })
    }

    private func record(_ kind: RunKind, _ command: String, _ project: Project, _ outcome: RunOutcome = .succeeded, after seconds: TimeInterval) async throws {
        let time = Timestamp.now().addingTimeInterval(seconds)
        try await store.saveRun(ToolRun(kind: kind, command: command, folder: project.rexFolder, startedAt: time, endedAt: time, outcome: outcome), diagnostics: [], for: project.id)
    }

    /// `package` is how the last step ended, or `nil` when it never ran.
    private func project(package: RunOutcome? = .succeeded) async throws -> (Project, PS5Output) {
        let project = try await store.create(sandbox.draft(game: sandbox.game())), output = PS5Output(project)
        let place = output.root.path.replacingOccurrences(of: sandbox.root.path + "/", with: "")
        for path in ["\(output.appID)/game/default.xex", "\(output.appID)/game/data/level.bin", "\(output.appID)/eboot.bin", "\(output.appID)/sce_sys/param.json", "settings.txt", "pkg/a.pkg", "notes.txt"] {
            try sandbox.file("\(place)/\(path)", "12345")
        }
        try sandbox.file(place.replacingOccurrences(of: "ps5", with: "generated/default/a.cpp"), "code")
        try await record(.ps5Files, "cp x '\(output.app.path)/.game-unfinished'", project, after: 1)
        try await record(.ps5Build, "build \(output.appID) Title", project, after: 2)
        if let package { try await record(.ps5Package, "pack", project, package, after: 3) }
        return (project, output)
    }

    private func has(_ url: URL) -> Bool { files.fileExists(atPath: url.path) }

    @Test func removesOnlyTheUnpackedGame() async throws {
        let (project, output) = try await project(), source = try await sandbox.snapshot(sandbox.url("game"))
        let found = try await recompiler.leftovers(of: project)
        #expect(found.items.map(\.lastPathComponent) == ["game"] && found.bytes == 10 && found.kept == nil, "\(found)")
        #expect(output.hasGame, "Looking changes nothing")
        try await recompiler.removeLeftovers(of: project)
        #expect(try files.contentsOfDirectory(atPath: output.app.path).sorted() == ["eboot.bin", "sce_sys"])
        #expect(try files.contentsOfDirectory(atPath: output.root.path).sorted() == [output.appID, "notes.txt", "pkg", "settings.txt"].sorted())
        #expect(has(output.packages.appending(path: "a.pkg")) && has(project.rexFolder.appending(path: "generated/default/a.cpp")))
        #expect(try await sandbox.snapshot(sandbox.url("game")) == source, "The original files must stay as they are")
        #expect(try await recompiler.leftovers(of: project) == Leftovers())
    }

    @Test(arguments: [nil, RunOutcome.failed, .cancelled, .interrupted]) func keepsAGameWithoutAFinishedPackage(_ outcome: RunOutcome?) async throws {
        let (project, output) = try await project(package: outcome)
        let found = try await recompiler.removeLeftovers(of: project)
        #expect(found.items.isEmpty && found.kept != nil && output.hasGame)
    }

    @Test func aLaterFailureKeepsTheGame() async throws {
        let (project, output) = try await project()
        try await record(.ps5Package, "pack", project, .failed, after: 4)
        try await recompiler.removeLeftovers(of: project)
        #expect(output.hasGame)
    }

    @Test func keepsWhatWasUnpackedAfterThePackage() async throws {
        let (project, output) = try await project()
        try await record(.ps5Files, "cp x '\(output.app.path)/.game-unfinished'", project, after: 5)
        try await recompiler.removeLeftovers(of: project)
        #expect(output.hasGame)
    }

    @Test func keepsAGameThatCannotBeMadeAgain() async throws {
        let (project, output) = try await project()
        try files.removeItem(at: sandbox.url("game"))
        #expect(try await recompiler.removeLeftovers(of: project).kept?.contains("missing") == true)
        #expect(output.hasGame)
    }

    @Test func keepsFilesThatSomebodyAdded() async throws {
        let (project, output) = try await project()
        // The recorded end of unpacking is a second ahead, and a second is allowed on top.
        try await Task.sleep(for: .seconds(2.5))
        let mine = output.game.appending(path: "data/mine.bin")
        try Data("mine".utf8).write(to: mine)
        try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0), .creationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: mine.path)
        #expect(try await recompiler.removeLeftovers(of: project).kept?.contains("data/mine.bin") == true)
        #expect(output.hasGame && has(mine))
    }

    @Test func doesNotFollowLinks() async throws {
        let (project, output) = try await project()
        let outside = try sandbox.folder("outside")
        try files.moveItem(at: output.game, to: outside.appending(path: "game"))
        try files.createSymbolicLink(at: output.game, withDestinationURL: outside.appending(path: "game"))
        #expect(try await recompiler.removeLeftovers(of: project).items.isEmpty)
        try files.removeItem(at: output.game)
        try files.moveItem(at: outside.appending(path: "game"), to: output.game)
        try files.moveItem(at: output.root, to: outside.appending(path: "ps5"))
        try files.createSymbolicLink(at: output.root, withDestinationURL: outside.appending(path: "ps5"))
        #expect(try await recompiler.removeLeftovers(of: project).items.isEmpty)
        #expect(output.hasGame)
    }

    @Test func aLinkInsideTheGameIsRemovedButNotWhatItNames() async throws {
        let (project, output) = try await project()
        let outside = try sandbox.file("outside/keep.bin", "x")
        try files.createSymbolicLink(at: output.game.appending(path: "link"), withDestinationURL: outside.deletingLastPathComponent())
        try await recompiler.removeLeftovers(of: project)
        #expect(!has(output.game) && has(outside))
    }

    @Test func removesWhatAnEarlierAppIDAndInterruptedStepsLeft() async throws {
        var (project, output) = try await project()
        let old = output.app
        for path in [".make-pkg.aB3dE6/app/game/x.bin", ".make-pkg.notes"] { try write(output.packages.appending(path: path)) }
        try write(old.appending(path: ".disc2-unfinished/x.bin"))
        let foreign = output.root.appending(path: "PPSA00001/eboot.bin")
        try write(foreign)
        project.ps5AppID = "PPSA90001"
        project = try await store.save(project)
        output = PS5Output(project)
        try await recompiler.removeLeftovers(of: project)
        #expect(!has(old), "Nothing is left of the earlier app id")
        #expect(has(foreign), "The app has no record of making this program")
        #expect(try files.contentsOfDirectory(atPath: output.packages.path).sorted() == [".make-pkg.notes", "a.pkg"])
    }

    private func write(_ file: URL) throws {
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("12345".utf8).write(to: file)
    }

    @Test func anInterruptedRemovalIsNotTakenForAGame() async throws {
        let (project, output) = try await project()
        try files.moveItem(at: output.game, to: output.app.appending(path: ".game-unfinished"))
        #expect(!output.hasGame)
        try await recompiler.removeLeftovers(of: project)
        #expect(try files.contentsOfDirectory(atPath: output.app.path).sorted() == ["eboot.bin", "sce_sys"])
    }
}
