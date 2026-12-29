import Foundation

/// The list of known projects. Each project's own file is the authority for its content.
struct LibraryDatabase {
    struct Entry {
        var id: UUID
        var displayName: String
        var folder: URL
        var lastOpenedAt: Date?
    }

    private let connection: SQLiteConnection

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        connection = try SQLiteConnection(url: url, create: true)
        try Migrations.apply(Migrations.library, to: connection)
    }

    func entries() throws -> [Entry] {
        try connection.query("SELECT * FROM library_project ORDER BY display_name COLLATE NOCASE, id;").compactMap(entry)
    }

    func entry(_ id: UUID) throws -> Entry? {
        try connection.query("SELECT * FROM library_project WHERE id = ?;", [.text(id.uuidString)]).first.flatMap(entry)
    }

    /// Adds a project, or updates its name and folder. A stale entry for the same folder is replaced.
    func put(id: UUID, displayName: String, folder: URL) throws {
        try connection.transaction {
            try connection.query("DELETE FROM library_project WHERE folder_path = ? AND id <> ?;", [.text(folder.path), .text(id.uuidString)])
            try connection.query("""
                INSERT INTO library_project (id, display_name, folder_path) VALUES (?, ?, ?)
                ON CONFLICT (id) DO UPDATE SET display_name = excluded.display_name, folder_path = excluded.folder_path;
                """, [.text(id.uuidString), .text(displayName), .text(folder.path)])
        }
    }

    func markOpened(_ id: UUID, at date: Date) throws {
        try connection.query("UPDATE library_project SET last_opened_at = ? WHERE id = ?;", [.text(Timestamp.string(from: date)), .text(id.uuidString)])
    }

    func remove(_ id: UUID) throws {
        try connection.transaction {
            try connection.query("DELETE FROM library_project WHERE id = ?;", [.text(id.uuidString)])
            try connection.query("DELETE FROM app_state WHERE key = 'active_project' AND value = ?;", [.text(id.uuidString)])
        }
    }

    func activeProjectID() throws -> UUID? {
        try connection.query("SELECT value FROM app_state WHERE key = 'active_project';").first?["value"]?.text.flatMap(UUID.init(uuidString:))
    }

    func setActiveProject(_ id: UUID?) throws {
        if let id {
            try connection.query("INSERT INTO app_state (key, value) VALUES ('active_project', ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value;", [.text(id.uuidString)])
        } else {
            try connection.query("DELETE FROM app_state WHERE key = 'active_project';")
        }
    }

    // MARK: App ids

    /// The games of all projects so far, the one used last at the end.
    func knownGames() throws -> [KnownGame] { try state("known_games") ?? [] }
    func setKnownGames(_ games: [KnownGame]) throws { try setState("known_games", games) }

    /// The version number of the last package of each app id.
    func packageNumbers() throws -> [String: String] { try state("package_numbers") ?? [:] }
    func setPackageNumbers(_ numbers: [String: String]) throws { try setState("package_numbers", numbers) }

    private func state<Value: Decodable>(_ key: String) throws -> Value? {
        guard let text = try connection.query("SELECT value FROM app_state WHERE key = ?;", [.text(key)]).first?["value"]?.text else { return nil }
        return try? JSONDecoder().decode(Value.self, from: Data(text.utf8))
    }

    private func setState(_ key: String, _ value: some Encodable) throws {
        let text = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        try connection.query("INSERT INTO app_state (key, value) VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value;", [.text(key), .text(text)])
    }

    // MARK: SDKs

    func sdks() throws -> [SDKInstallation] {
        try connection.query("SELECT * FROM sdk ORDER BY added_at DESC, rowid DESC;").compactMap { row in
            guard let id = row["id"]?.text.flatMap(UUID.init(uuidString:)), let path = row["folder_path"]?.text, let version = row["version"]?.text,
                  let kind = row["kind"]?.text.flatMap(SDKKind.init(rawValue:)), let added = row["added_at"]?.text.flatMap(Timestamp.date(from:)) else { return nil }
            return SDKInstallation(id: id, folder: URL(filePath: path, directoryHint: .isDirectory), version: version,
                                   commit: row["source_commit"]?.text, kind: kind, packageSHA256: row["package_sha256"]?.text, addedAt: added)
        }
    }

    /// Adds an SDK. An earlier entry for the same folder is replaced.
    func put(_ sdk: SDKInstallation) throws {
        try connection.transaction {
            try connection.query("DELETE FROM sdk WHERE folder_path = ? OR id = ?;", [.text(sdk.folder.path), .text(sdk.id.uuidString)])
            try connection.query("INSERT INTO sdk (id, folder_path, version, source_commit, kind, package_sha256, added_at) VALUES (?, ?, ?, ?, ?, ?, ?);", [
                .text(sdk.id.uuidString), .text(sdk.folder.path), .text(sdk.version), SQLiteValue(sdk.commit), .text(sdk.kind.rawValue),
                SQLiteValue(sdk.packageSHA256), .text(Timestamp.string(from: sdk.addedAt)),
            ])
        }
    }

    func removeSDK(_ id: UUID) throws { try connection.query("DELETE FROM sdk WHERE id = ?;", [.text(id.uuidString)]) }

    private func entry(_ row: SQLiteConnection.Row) -> Entry? {
        guard let id = row["id"]?.text.flatMap(UUID.init(uuidString:)),
              let name = row["display_name"]?.text, let path = row["folder_path"]?.text else { return nil }
        return Entry(
            id: id, displayName: name, folder: URL(filePath: path, directoryHint: .isDirectory),
            lastOpenedAt: row["last_opened_at"]?.text.flatMap(Timestamp.date(from:))
        )
    }
}
