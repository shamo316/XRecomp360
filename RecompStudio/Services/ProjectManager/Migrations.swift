import Foundation

public struct Migration: Sendable {
    public let version: Int64
    public let sql: String

    public init(version: Int64, sql: String) {
        self.version = version
        self.sql = sql
    }
}

public enum Migrations {
    public static let library = [
        Migration(version: 1, sql: """
            CREATE TABLE library_project (
              id TEXT PRIMARY KEY,
              display_name TEXT NOT NULL,
              folder_path TEXT NOT NULL UNIQUE,
              last_opened_at TEXT
            );
            CREATE TABLE app_state (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            """),
        Migration(version: 2, sql: """
            CREATE TABLE sdk (
              id TEXT PRIMARY KEY,
              folder_path TEXT NOT NULL UNIQUE,
              version TEXT NOT NULL,
              source_commit TEXT,
              kind TEXT NOT NULL CHECK (kind IN ('prebuilt','sourceBuild','chosenFolder')),
              package_sha256 TEXT,
              added_at TEXT NOT NULL
            );
            """),
    ]

    public static let project = [
        Migration(version: 1, sql: """
            CREATE TABLE project (
              id TEXT PRIMARY KEY,
              display_name TEXT NOT NULL,
              rex_name TEXT NOT NULL,
              details TEXT NOT NULL DEFAULT '',
              origin TEXT NOT NULL CHECK (origin IN ('created','importedReXGlue')),
              rex_project_path TEXT,
              game_source_path TEXT,
              game_source_kind TEXT CHECK (game_source_kind IN ('folder','package','discImage')),
              entrypoint_path TEXT,
              output_folder_path TEXT NOT NULL,
              sdk_version TEXT,
              sdk_commit TEXT,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL
            );
            CREATE TABLE source_file (
              id INTEGER PRIMARY KEY,
              project_id TEXT NOT NULL REFERENCES project(id) ON DELETE CASCADE,
              role TEXT NOT NULL CHECK (role IN ('entrypoint','gameImage')),
              path TEXT NOT NULL,
              byte_count INTEGER NOT NULL,
              modified_at TEXT NOT NULL,
              sha256 TEXT,
              recorded_at TEXT NOT NULL,
              UNIQUE (project_id, role)
            );
            CREATE TABLE event (
              id INTEGER PRIMARY KEY,
              project_id TEXT NOT NULL REFERENCES project(id) ON DELETE CASCADE,
              at TEXT NOT NULL,
              level TEXT NOT NULL,
              message TEXT NOT NULL
            );
            """),
        Migration(version: 2, sql: """
            ALTER TABLE project ADD COLUMN build_configuration TEXT NOT NULL DEFAULT 'Release';
            ALTER TABLE project ADD COLUMN build_jobs INTEGER;
            ALTER TABLE project ADD COLUMN allows_import_writes INTEGER NOT NULL DEFAULT 0;
            CREATE TABLE run (
              id TEXT PRIMARY KEY,
              project_id TEXT NOT NULL REFERENCES project(id) ON DELETE CASCADE,
              kind TEXT NOT NULL CHECK (kind IN ('createProject','codegen','configure','build')),
              command TEXT NOT NULL,
              folder_path TEXT NOT NULL,
              log_path TEXT,
              sdk_version TEXT,
              sdk_commit TEXT,
              configuration TEXT,
              is_forced INTEGER NOT NULL DEFAULT 0,
              started_at TEXT NOT NULL,
              ended_at TEXT,
              exit_code INTEGER,
              outcome TEXT NOT NULL CHECK (outcome IN ('running','succeeded','failed','cancelled','interrupted')),
              summary TEXT,
              image_name TEXT,
              title_id TEXT,
              media_id TEXT,
              image_version TEXT,
              generated_bytes INTEGER,
              error_count INTEGER NOT NULL DEFAULT 0,
              warning_count INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX run_by_start ON run (project_id, started_at);
            CREATE TABLE diagnostic (
              id INTEGER PRIMARY KEY,
              run_id TEXT NOT NULL REFERENCES run(id) ON DELETE CASCADE,
              severity TEXT NOT NULL CHECK (severity IN ('error','warning')),
              message TEXT NOT NULL,
              file TEXT,
              line INTEGER,
              address TEXT,
              call_site TEXT,
              category TEXT
            );
            CREATE INDEX diagnostic_by_run ON diagnostic (run_id);
            """),
        // A module row belongs to one exact executable. When the game file changes, a new row becomes current, so that
        // notes, hints and test results never move to other code.
        Migration(version: 3, sql: """
            CREATE TABLE variant (
              id INTEGER PRIMARY KEY,
              name TEXT NOT NULL UNIQUE COLLATE NOCASE,
              is_main INTEGER NOT NULL DEFAULT 0,
              source_path TEXT,
              source_kind TEXT,
              entrypoint_path TEXT,
              file_path TEXT,
              byte_count INTEGER,
              modified_at TEXT,
              sha256 TEXT,
              recorded_at TEXT
            );
            CREATE TABLE module (
              id INTEGER PRIMARY KEY,
              variant_id INTEGER NOT NULL REFERENCES variant(id) ON DELETE CASCADE,
              name TEXT NOT NULL COLLATE NOCASE,
              is_current INTEGER NOT NULL DEFAULT 1,
              guest_path TEXT,
              file_path TEXT,
              code_identity TEXT,
              info TEXT,
              analyzed_at TEXT,
              function_count INTEGER,
              reported_count INTEGER,
              functions_at TEXT,
              functions_sdk TEXT,
              functions_stamp TEXT
            );
            CREATE UNIQUE INDEX current_module ON module (variant_id, name) WHERE is_current = 1;
            INSERT INTO variant (id, name, is_main) VALUES (1, 'main', 1);
            INSERT INTO module (variant_id, name) VALUES (1, 'default');
            CREATE TABLE function (
              module_id INTEGER NOT NULL REFERENCES module(id) ON DELETE CASCADE,
              address INTEGER NOT NULL,
              name TEXT NOT NULL,
              instructions INTEGER,
              file TEXT,
              first_line INTEGER,
              last_line INTEGER,
              imports TEXT,
              unresolved TEXT,
              untranslated TEXT,
              digest TEXT,
              PRIMARY KEY (module_id, address)
            ) WITHOUT ROWID;
            CREATE TABLE function_call (
              module_id INTEGER NOT NULL REFERENCES module(id) ON DELETE CASCADE,
              callee INTEGER NOT NULL,
              caller INTEGER NOT NULL,
              PRIMARY KEY (module_id, callee, caller)
            ) WITHOUT ROWID;
            CREATE INDEX call_by_caller ON function_call (module_id, caller);
            CREATE TABLE hint (
              module_id INTEGER NOT NULL REFERENCES module(id) ON DELETE CASCADE,
              address INTEGER NOT NULL,
              name TEXT,
              size INTEGER,
              reason TEXT NOT NULL,
              profile TEXT,
              PRIMARY KEY (module_id, address)
            );
            CREATE TABLE hook (
              id INTEGER PRIMARY KEY,
              module_id INTEGER NOT NULL REFERENCES module(id) ON DELETE CASCADE,
              address INTEGER NOT NULL,
              name TEXT NOT NULL,
              template TEXT NOT NULL,
              file TEXT NOT NULL,
              created_at TEXT NOT NULL
            );
            CREATE TABLE note (
              kind TEXT NOT NULL,
              module_id INTEGER REFERENCES module(id) ON DELETE CASCADE,
              key TEXT NOT NULL,
              text TEXT NOT NULL,
              updated_at TEXT NOT NULL
            );
            CREATE UNIQUE INDEX note_by_subject ON note (kind, ifnull(module_id, 0), key);
            CREATE TABLE evidence (
              id INTEGER PRIMARY KEY,
              kind TEXT NOT NULL,
              module_id INTEGER REFERENCES module(id) ON DELETE CASCADE,
              key TEXT NOT NULL,
              at TEXT NOT NULL,
              passed INTEGER NOT NULL,
              method TEXT NOT NULL,
              result TEXT NOT NULL,
              sdk_version TEXT,
              build_run_id TEXT,
              code_digest TEXT
            );
            CREATE TABLE profile (
              id INTEGER PRIMARY KEY,
              module_id INTEGER NOT NULL REFERENCES module(id) ON DELETE CASCADE,
              name TEXT NOT NULL,
              json TEXT NOT NULL,
              applied_at TEXT NOT NULL,
              UNIQUE (module_id, name)
            );
            """),
        // SQLite cannot change a CHECK, so the runs move to a new table without the list of kinds. Their diagnostics move
        // first: dropping the old runs would delete them.
        Migration(version: 4, sql: """
            ALTER TABLE project ADD COLUMN ps5_title TEXT;
            ALTER TABLE project ADD COLUMN ps5_app_id TEXT;
            CREATE TABLE new_run (
              id TEXT PRIMARY KEY,
              project_id TEXT NOT NULL REFERENCES project(id) ON DELETE CASCADE,
              kind TEXT NOT NULL,
              command TEXT NOT NULL,
              folder_path TEXT NOT NULL,
              log_path TEXT,
              sdk_version TEXT,
              sdk_commit TEXT,
              configuration TEXT,
              is_forced INTEGER NOT NULL DEFAULT 0,
              started_at TEXT NOT NULL,
              ended_at TEXT,
              exit_code INTEGER,
              outcome TEXT NOT NULL CHECK (outcome IN ('running','succeeded','failed','cancelled','interrupted')),
              summary TEXT,
              image_name TEXT,
              title_id TEXT,
              media_id TEXT,
              image_version TEXT,
              generated_bytes INTEGER,
              error_count INTEGER NOT NULL DEFAULT 0,
              warning_count INTEGER NOT NULL DEFAULT 0
            );
            INSERT INTO new_run SELECT id, project_id, kind, command, folder_path, log_path, sdk_version, sdk_commit, configuration, is_forced,
              started_at, ended_at, exit_code, outcome, summary, image_name, title_id, media_id, image_version, generated_bytes, error_count,
              warning_count FROM run ORDER BY rowid;
            CREATE TABLE new_diagnostic (
              id INTEGER PRIMARY KEY,
              run_id TEXT NOT NULL REFERENCES new_run(id) ON DELETE CASCADE,
              severity TEXT NOT NULL CHECK (severity IN ('error','warning')),
              message TEXT NOT NULL,
              file TEXT,
              line INTEGER,
              address TEXT,
              call_site TEXT,
              category TEXT
            );
            INSERT INTO new_diagnostic SELECT id, run_id, severity, message, file, line, address, call_site, category FROM diagnostic;
            DROP TABLE diagnostic;
            DROP TABLE run;
            ALTER TABLE new_run RENAME TO run;
            ALTER TABLE new_diagnostic RENAME TO diagnostic;
            CREATE INDEX run_by_start ON run (project_id, started_at);
            CREATE INDEX diagnostic_by_run ON diagnostic (run_id);
            """),
    ]

    /// Brings a database to the newest version. Each step is one transaction.
    /// A copy of an existing file is made before its first change.
    public static func apply(_ migrations: [Migration], to connection: SQLiteConnection) throws {
        let current = try connection.userVersion()
        let newest = migrations.last?.version ?? 0
        guard current <= newest else {
            throw AppError(
                title: "This project data was made by a newer XRecomp360",
                explanation: "\(connection.url.path) uses data version \(current). This app reads up to version \(newest).",
                suggestion: "Open it with the newer version of XRecomp360. Nothing was changed."
            )
        }
        let pending = migrations.filter { $0.version > current }
        guard !pending.isEmpty else { return }

        if current > 0 {
            let backup = connection.url.appendingPathExtension("v\(current).backup")
            if !FileManager.default.fileExists(atPath: backup.path) {
                try FileManager.default.copyItem(at: connection.url, to: backup)
            }
        }
        for migration in pending {
            try connection.transaction {
                // Another connection may have done this step while this one waited for its turn.
                guard try connection.userVersion() < migration.version else { return }
                try connection.execute(migration.sql)
                try connection.execute("PRAGMA user_version = \(migration.version);")
            }
        }
    }
}
