import Foundation

/// `recompstudio.sqlite` inside one project folder.
struct ProjectDatabase {
    static let fileName = "recompstudio.sqlite"

    let connection: SQLiteConnection
    private let folder: URL

    static func url(in folder: URL) -> URL { folder.appending(path: fileName) }

    init(folder: URL, create: Bool) throws {
        let url = Self.url(in: folder)
        if !create, !FileManager.default.fileExists(atPath: url.path) {
            throw AppError(
                title: "This is not an XRecomp360 project",
                explanation: "There is no \(Self.fileName) in \(folder.path).",
                suggestion: "If the project was moved, choose its new folder with Open Existing Project. To add a ReXGlue project, use Import ReXGlue Project."
            )
        }
        // One form for every folder URL, so that equal projects compare as equal.
        self.folder = URL(filePath: folder.standardizedFileURL.path, directoryHint: .isDirectory)
        connection = try SQLiteConnection(url: url, create: create)
        if !create, try connection.userVersion() == 0 {
            throw AppError(
                title: "This is not an XRecomp360 project",
                explanation: "\(url.path) has no XRecomp360 data.",
                suggestion: "Choose another folder."
            )
        }
        try Migrations.apply(Migrations.project, to: connection)
    }

    func load() throws -> (project: Project, source: SourceFile?) {
        guard let row = try connection.query("SELECT * FROM project LIMIT 1;").first,
              let id = row["id"]?.text.flatMap(UUID.init(uuidString:)),
              let origin = row["origin"]?.text.flatMap(ProjectOrigin.init(rawValue:)),
              let displayName = row["display_name"]?.text, let rexName = row["rex_name"]?.text,
              let output = row["output_folder_path"]?.text,
              let created = row["created_at"]?.text.flatMap(Timestamp.date(from:)),
              let updated = row["updated_at"]?.text.flatMap(Timestamp.date(from:)) else {
            throw AppError(
                title: "The project data is incomplete",
                explanation: "\(connection.url.path) does not hold a complete project.",
                suggestion: "Restore the file from a backup, or create the project again. Nothing was changed."
            )
        }
        let source = try self.source(projectID: id)
        var project = Project(
            id: id, displayName: displayName, rexName: rexName, details: row["details"]?.text ?? "",
            origin: origin, folder: folder,
            rexProjectFolder: row["rex_project_path"]?.text.map { URL(filePath: $0, directoryHint: .isDirectory) },
            gameSource: gameSource(row), entrypointPath: row["entrypoint_path"]?.text,
            outputFolder: output.hasPrefix("/")
                ? URL(filePath: output, directoryHint: .isDirectory)
                : folder.appending(path: output, directoryHint: .isDirectory),
            sdkVersion: row["sdk_version"]?.text, sdkCommit: row["sdk_commit"]?.text,
            createdAt: created, updatedAt: updated
        )
        project.buildConfiguration = row["build_configuration"]?.text.flatMap(BuildConfiguration.init(rawValue:)) ?? .release
        project.buildJobs = row["build_jobs"]?.integer.map(Int.init)
        project.allowsImportWrites = row["allows_import_writes"]?.integer == 1
        project.ps5Title = row["ps5_title"]?.text
        project.ps5AppID = row["ps5_app_id"]?.text
        return (project, source)
    }

    /// Writes the project, its executable record and one event together.
    func save(_ project: Project, source: SourceFile?, event: String, level: LogLevel = .info) throws {
        try connection.transaction {
            try connection.query("""
                INSERT INTO project (id, display_name, rex_name, details, origin, rex_project_path, game_source_path,
                                     game_source_kind, entrypoint_path, output_folder_path, sdk_version, sdk_commit, created_at, updated_at,
                                     build_configuration, build_jobs, allows_import_writes, ps5_title, ps5_app_id)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (id) DO UPDATE SET
                  display_name = excluded.display_name, rex_name = excluded.rex_name, details = excluded.details,
                  rex_project_path = excluded.rex_project_path, game_source_path = excluded.game_source_path,
                  game_source_kind = excluded.game_source_kind, entrypoint_path = excluded.entrypoint_path,
                  output_folder_path = excluded.output_folder_path, sdk_version = excluded.sdk_version,
                  sdk_commit = excluded.sdk_commit, updated_at = excluded.updated_at,
                  build_configuration = excluded.build_configuration, build_jobs = excluded.build_jobs,
                  allows_import_writes = excluded.allows_import_writes, ps5_title = excluded.ps5_title, ps5_app_id = excluded.ps5_app_id;
                """, [
                    .text(project.id.uuidString), .text(project.displayName), .text(project.rexName), .text(project.details),
                    .text(project.origin.rawValue), SQLiteValue(project.rexProjectFolder?.path), SQLiteValue(project.gameSource?.url.path),
                    SQLiteValue(project.gameSource?.kind.rawValue), SQLiteValue(project.entrypointPath),
                    .text(stored(project.outputFolder)), SQLiteValue(project.sdkVersion), SQLiteValue(project.sdkCommit),
                    .text(Timestamp.string(from: project.createdAt)), .text(Timestamp.string(from: project.updatedAt)),
                    .text(project.buildConfiguration.rawValue), project.buildJobs.map { .integer(Int64($0)) } ?? .null,
                    .integer(project.allowsImportWrites ? 1 : 0), SQLiteValue(project.ps5Title), SQLiteValue(project.ps5AppID),
                ])
            try connection.query("DELETE FROM source_file WHERE project_id = ?;", [.text(project.id.uuidString)])
            if let source {
                try connection.query("""
                    INSERT INTO source_file (project_id, role, path, byte_count, modified_at, sha256, recorded_at) VALUES (?, ?, ?, ?, ?, ?, ?);
                    """, [
                        .text(project.id.uuidString), .text(project.gameSource?.kind == .folder ? "entrypoint" : "gameImage"),
                        .text(source.url.path), .integer(source.byteCount), .text(Timestamp.string(from: source.modifiedAt)),
                        SQLiteValue(source.sha256), .text(Timestamp.string(from: source.recordedAt)),
                    ])
            }
            try addEvent(projectID: project.id, level: level, message: event)
        }
    }

    func addEvent(projectID: UUID, level: LogLevel, message: String) throws {
        try connection.query("INSERT INTO event (project_id, at, level, message) VALUES (?, ?, ?, ?);",
                             [.text(projectID.uuidString), .text(Timestamp.string(from: .now)), .text(level.rawValue), .text(message)])
    }

    func events(limit: Int) throws -> [ProjectEvent] {
        try connection.query("SELECT id, at, level, message FROM event ORDER BY id DESC LIMIT ?;", [.integer(Int64(limit))]).compactMap { row in
            guard let id = row["id"]?.integer, let at = row["at"]?.text.flatMap(Timestamp.date(from:)),
                  let level = row["level"]?.text.flatMap(LogLevel.init(rawValue:)), let message = row["message"]?.text else { return nil }
            return ProjectEvent(id: id, at: at, level: level, message: message)
        }
    }

    // MARK: Runs

    /// Adds a run, or updates it when it ends. The diagnostics replace the earlier ones of the same run.
    func save(_ run: ToolRun, diagnostics: [Diagnostic], projectID: UUID) throws {
        try connection.transaction {
            try connection.query("""
                INSERT INTO run (id, project_id, kind, command, folder_path, log_path, sdk_version, sdk_commit, configuration, is_forced,
                                 started_at, ended_at, exit_code, outcome, summary, image_name, title_id, media_id, image_version,
                                 generated_bytes, error_count, warning_count)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (id) DO UPDATE SET
                  is_forced = excluded.is_forced, ended_at = excluded.ended_at, exit_code = excluded.exit_code, outcome = excluded.outcome, summary = excluded.summary,
                  image_name = excluded.image_name, title_id = excluded.title_id, media_id = excluded.media_id,
                  image_version = excluded.image_version, generated_bytes = excluded.generated_bytes,
                  error_count = excluded.error_count, warning_count = excluded.warning_count;
                """, [
                    .text(run.id.uuidString), .text(projectID.uuidString), .text(run.kind.rawValue), .text(run.command), .text(run.folder.path),
                    SQLiteValue(run.logFile.map(stored)), SQLiteValue(run.sdkVersion), SQLiteValue(run.sdkCommit),
                    SQLiteValue(run.configuration?.rawValue), .integer(run.isForced ? 1 : 0), .text(Timestamp.string(from: run.startedAt)),
                    SQLiteValue(run.endedAt.map(Timestamp.string(from:))), SQLiteValue(run.exitCode), .text(run.outcome.rawValue),
                    SQLiteValue(run.summary), SQLiteValue(run.image?.name), SQLiteValue(run.image?.titleID), SQLiteValue(run.image?.mediaID),
                    SQLiteValue(run.image?.version), run.generatedBytes.map(SQLiteValue.integer) ?? .null,
                    .integer(Int64(run.errorCount)), .integer(Int64(run.warningCount)),
                ])
            try connection.query("DELETE FROM diagnostic WHERE run_id = ?;", [.text(run.id.uuidString)])
            for item in diagnostics {
                try connection.query("INSERT INTO diagnostic (run_id, severity, message, file, line, address, call_site, category) VALUES (?, ?, ?, ?, ?, ?, ?, ?);", [
                    .text(run.id.uuidString), .text(item.severity.rawValue), .text(item.message), SQLiteValue(item.file),
                    SQLiteValue(item.line), SQLiteValue(item.address), SQLiteValue(item.callSite), SQLiteValue(item.category),
                ])
            }
        }
    }

    func runs(limit: Int) throws -> [ToolRun] {
        try connection.query("SELECT * FROM run ORDER BY started_at DESC, rowid DESC LIMIT ?;", [.integer(Int64(limit))]).compactMap(run)
    }

    /// The run that made the generated code as it is now.
    func lastSuccessfulCodegen() throws -> ToolRun? {
        try connection.query("SELECT * FROM run WHERE kind = 'codegen' AND outcome = 'succeeded' ORDER BY started_at DESC, rowid DESC LIMIT 1;").compactMap(run).first
    }

    func diagnostics(runID: UUID) throws -> [Diagnostic] {
        try connection.query("SELECT * FROM diagnostic WHERE run_id = ? ORDER BY id;", [.text(runID.uuidString)]).compactMap { row in
            guard let severity = row["severity"]?.text.flatMap(Diagnostic.Severity.init(rawValue:)), let message = row["message"]?.text else { return nil }
            return Diagnostic(severity, message, file: row["file"]?.text, line: row["line"]?.integer.map(Int.init),
                              address: row["address"]?.text, callSite: row["call_site"]?.text, category: row["category"]?.text)
        }
    }

    /// A run that is still marked as running belongs to an app that ended before the tool did.
    func closeAbandonedRuns(except live: Set<UUID>) throws -> Int {
        let abandoned = try connection.query("SELECT id FROM run WHERE outcome = 'running';").compactMap { $0["id"]?.text }
            .filter { id in !live.contains { $0.uuidString == id } }
        for id in abandoned { try connection.query("UPDATE run SET outcome = 'interrupted' WHERE id = ?;", [.text(id)]) }
        return abandoned.count
    }

    private func run(_ row: SQLiteConnection.Row) -> ToolRun? {
        guard let id = row["id"]?.text.flatMap(UUID.init(uuidString:)), let kind = row["kind"]?.text.flatMap(RunKind.init(rawValue:)),
              let command = row["command"]?.text, let path = row["folder_path"]?.text,
              let started = row["started_at"]?.text.flatMap(Timestamp.date(from:)),
              let outcome = row["outcome"]?.text.flatMap(RunOutcome.init(rawValue:)) else { return nil }
        return ToolRun(
            id: id, kind: kind, command: command, folder: URL(filePath: path, directoryHint: .isDirectory),
            logFile: row["log_path"]?.text.map { $0.hasPrefix("/") ? URL(filePath: $0) : folder.appending(path: $0) },
            sdkVersion: row["sdk_version"]?.text, sdkCommit: row["sdk_commit"]?.text,
            configuration: row["configuration"]?.text.flatMap(BuildConfiguration.init(rawValue:)), isForced: row["is_forced"]?.integer == 1,
            startedAt: started, endedAt: row["ended_at"]?.text.flatMap(Timestamp.date(from:)), exitCode: row["exit_code"]?.integer.map(Int.init),
            outcome: outcome, summary: row["summary"]?.text,
            image: row["image_name"]?.text.map {
                ImageIdentity(name: $0, titleID: row["title_id"]?.text, mediaID: row["media_id"]?.text, version: row["image_version"]?.text)
            },
            generatedBytes: row["generated_bytes"]?.integer, errorCount: Int(row["error_count"]?.integer ?? 0),
            warningCount: Int(row["warning_count"]?.integer ?? 0)
        )
    }

    private func source(projectID: UUID) throws -> SourceFile? {
        guard let row = try connection.query("SELECT * FROM source_file WHERE project_id = ?;", [.text(projectID.uuidString)]).first,
              let path = row["path"]?.text, let size = row["byte_count"]?.integer, let modified = row["modified_at"]?.text.flatMap(Timestamp.date(from:)),
              let recorded = row["recorded_at"]?.text.flatMap(Timestamp.date(from:)) else { return nil }
        return SourceFile(url: URL(filePath: path), byteCount: size, modifiedAt: modified, sha256: row["sha256"]?.text, recordedAt: recorded)
    }

    private func gameSource(_ row: SQLiteConnection.Row) -> GameSource? {
        guard let path = row["game_source_path"]?.text,
              let kind = row["game_source_kind"]?.text.flatMap(GameSourceKind.init(rawValue:)) else { return nil }
        return GameSource(kind: kind, url: URL(filePath: path, directoryHint: kind == .folder ? .isDirectory : .notDirectory))
    }

    /// A path inside the project is stored relative to it, so the project can be moved.
    private func stored(_ url: URL) -> String {
        let root = folder.standardizedFileURL.path + "/", path = url.standardizedFileURL.path
        return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
    }
}
