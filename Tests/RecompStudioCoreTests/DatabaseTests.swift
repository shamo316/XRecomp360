import Foundation
import Testing
@testable import RecompStudioCore

@Suite struct DatabaseTests {
    let sandbox: Sandbox
    init() throws { sandbox = try Sandbox() }

    @Test func createsAndReopens() throws {
        let url = sandbox.url("a.sqlite")
        do {
            let connection = try SQLiteConnection(url: url, create: true)
            try Migrations.apply(Migrations.project, to: connection)
        }
        let connection = try SQLiteConnection(url: url, create: false)
        try Migrations.apply(Migrations.project, to: connection)
        #expect(try connection.userVersion() == 4)
        #expect(try connection.query("SELECT * FROM project;").isEmpty)
    }

    @Test func refusesNewerVersionWithoutChangingIt() throws {
        let connection = try SQLiteConnection(url: sandbox.url("a.sqlite"), create: true)
        try connection.execute("PRAGMA user_version = 99;")
        #expect(throws: AppError.self) { try Migrations.apply(Migrations.project, to: connection) }
        #expect(try connection.userVersion() == 99)
    }

    @Test func undoesFailedWrite() throws {
        let connection = try SQLiteConnection(url: sandbox.url("a.sqlite"), create: true)
        try Migrations.apply(Migrations.library, to: connection)
        #expect(throws: AppError.self) {
            try connection.transaction {
                try connection.query("INSERT INTO app_state VALUES ('a', 'b');")
                try connection.query("INSERT INTO missing_table VALUES (1);")
            }
        }
        #expect(try connection.query("SELECT * FROM app_state;").isEmpty)
    }

    @Test func backsUpBeforeUpgrade() throws {
        let url = sandbox.url("a.sqlite")
        let connection = try SQLiteConnection(url: url, create: true)
        try Migrations.apply(Array(Migrations.library.prefix(1)), to: connection)
        try Migrations.apply(Migrations.library, to: connection)
        #expect(try connection.userVersion() == Migrations.library.count)
        let backup = try SQLiteConnection(url: url.appendingPathExtension("v1.backup"), create: false)
        #expect(try backup.userVersion() == 1)
    }

    @Test func rejectsFileThatIsNotADatabase() throws {
        let url = try sandbox.file("bad.sqlite", String(repeating: "not a database ", count: 100))
        #expect(throws: AppError.self) {
            let connection = try SQLiteConnection(url: url, create: false)
            _ = try connection.userVersion()
        }
    }

    /// A project that Phase 1 made keeps its data, and gets the standard build settings.
    @Test func upgradesAProjectFromVersionOne() async throws {
        let store = sandbox.store()
        let project = try await store.create(sandbox.draft(game: sandbox.game()))
        let url = ProjectDatabase.url(in: project.folder)
        do {
            let old = try SQLiteConnection(url: sandbox.url("old.sqlite"), create: true)
            try Migrations.apply(Array(Migrations.project.prefix(1)), to: old)
            try old.query("ATTACH DATABASE ? AS new;", [.text(url.path)])
            let names = try old.query("SELECT name FROM pragma_table_info('project');").compactMap { $0["name"]?.text }.joined(separator: ", ")
            try old.execute("INSERT INTO project (\(names)) SELECT \(names) FROM new.project; INSERT INTO source_file SELECT * FROM new.source_file; DETACH DATABASE new;")
        }
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        try FileManager.default.moveItem(at: sandbox.url("old.sqlite"), to: url)
        let upgraded = try await store.load(project.id)
        #expect(upgraded == project)
        #expect(upgraded.buildConfiguration == .release && upgraded.buildJobs == nil && !upgraded.allowsImportWrites)
    }

    /// The runs move to another table in version 4, and their problems must come along.
    @Test func upgradeKeepsRunsAndTheirProblems() throws {
        let connection = try SQLiteConnection(url: sandbox.url("a.sqlite"), create: true)
        try Migrations.apply(Array(Migrations.project.prefix(3)), to: connection)
        try connection.execute("""
            INSERT INTO project (id, display_name, rex_name, origin, output_folder_path, created_at, updated_at) VALUES ('p', 'a', 'a', 'created', 'rex', 'x', 'x');
            INSERT INTO run (id, project_id, kind, command, folder_path, started_at, outcome, summary) VALUES ('r', 'p', 'build', 'c', '/', 'x', 'failed', 'why');
            INSERT INTO diagnostic (run_id, severity, message) VALUES ('r', 'error', 'one'), ('r', 'warning', 'two');
            """)
        try Migrations.apply(Migrations.project, to: connection)
        #expect(try connection.query("SELECT summary FROM run;").compactMap { $0["summary"]?.text } == ["why"])
        #expect(try connection.query("SELECT message FROM diagnostic ORDER BY id;").compactMap { $0["message"]?.text } == ["one", "two"])
        try connection.execute("INSERT INTO run (id, project_id, kind, command, folder_path, started_at, outcome) VALUES ('s', 'p', 'ps5Build', 'c', '/', 'x', 'failed');")
        try connection.execute("DELETE FROM run WHERE id = 'r';")
        #expect(try connection.query("SELECT * FROM diagnostic;").isEmpty, "A removed run takes its problems with it")
    }

    @Test func keepsRunsAndMarksUnfinishedOnes() async throws {
        let store = sandbox.store()
        let project = try await store.create(sandbox.draft())
        var run = ToolRun(kind: .codegen, command: "tool a", folder: project.rexFolder, logFile: project.runLogFolder.appending(path: "a.log"),
                          sdkVersion: "0.16.0", sdkCommit: "abc")
        try await store.saveRun(run, diagnostics: [], for: project.id)
        #expect(try await store.runs(for: project.id, limit: 5) == [run])
        // The run belongs to this store, so opening the project does not call it interrupted.
        _ = try await store.open(project.id)
        #expect(try await store.runs(for: project.id, limit: 5).first?.outcome == .running)
        // A new store stands for the app after a restart.
        let restarted = sandbox.store()
        _ = try await restarted.open(project.id)
        #expect(try await restarted.runs(for: project.id, limit: 5).first?.outcome == .interrupted)

        run.isForced = true
        run.outcome = .succeeded
        run.exitCode = 0
        run.endedAt = Timestamp.now()
        run.image = ImageIdentity(name: "default.xex", titleID: "1", mediaID: "2", version: "3")
        run.generatedBytes = 5_000_000_000
        run.errorCount = 1
        let problem = Diagnostic(.error, "missing", address: "a", callSite: "b", category: "c")
        try await store.saveRun(run, diagnostics: [problem], for: project.id)
        #expect(try await store.runs(for: project.id, limit: 5) == [run])
        #expect(try await store.diagnostics(run: run.id, project: project.id) == [problem])
        #expect(try await store.lastSuccessfulCodegen(for: project.id) == run)
        #expect(!run.isCleanSuccess && run.outcomeTitle == "Written despite errors")
    }
}
