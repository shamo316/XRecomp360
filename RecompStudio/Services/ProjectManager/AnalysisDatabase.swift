import Foundation

/// Releases, modules, functions and what is known about them. Added in data version 3.
extension ProjectDatabase {
    // MARK: Releases and modules

    func releases(project: Project) throws -> [GameRelease] {
        let modules = try connection.query("SELECT * FROM module WHERE is_current = 1 ORDER BY guest_path IS NOT NULL, name;").compactMap(module)
        return try connection.query("SELECT * FROM variant ORDER BY is_main DESC, id;").compactMap { row in
            guard let id = row["id"]?.integer, let name = row["name"]?.text else { return nil }
            let isMain = row["is_main"]?.integer == 1
            return GameRelease(
                id: id, name: name, isMain: isMain,
                source: isMain ? project.gameSource : row["source_path"]?.text.flatMap { path in
                    row["source_kind"]?.text.flatMap(GameSourceKind.init(rawValue:)).map {
                        GameSource(kind: $0, url: URL(filePath: path, directoryHint: $0 == .folder ? .isDirectory : .notDirectory))
                    }
                },
                entrypointPath: isMain ? project.entrypointPath : row["entrypoint_path"]?.text,
                modules: modules.filter { $0.releaseID == id }
            )
        }
    }

    func addRelease(name: String, source: GameSource, entrypoint: String, file: SourceFile) throws {
        try connection.transaction {
            try connection.query("""
                INSERT INTO variant (name, source_path, source_kind, entrypoint_path, file_path, byte_count, modified_at, sha256, recorded_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
                """, [
                    .text(name), .text(source.url.path), .text(source.kind.rawValue), .text(entrypoint), .text(file.url.path), .integer(file.byteCount),
                    .text(Timestamp.string(from: file.modifiedAt)), SQLiteValue(file.sha256), .text(Timestamp.string(from: file.recordedAt)),
                ])
            try connection.query("INSERT INTO module (variant_id, name) SELECT id, 'default' FROM variant WHERE name = ?;", [.text(name)])
        }
    }

    func renameMainRelease(_ name: String) throws { try connection.query("UPDATE variant SET name = ? WHERE is_main = 1;", [.text(name)]) }

    func removeRelease(_ id: Int64) throws { try connection.query("DELETE FROM variant WHERE id = ? AND is_main = 0;", [.integer(id)]) }

    /// The recorded game files of the other releases.
    func releaseFiles() throws -> [SourceFile] {
        try connection.query("SELECT * FROM variant WHERE is_main = 0 ORDER BY id;").compactMap { row in
            guard let path = row["file_path"]?.text, let size = row["byte_count"]?.integer,
                  let modified = row["modified_at"]?.text.flatMap(Timestamp.date(from:)), let recorded = row["recorded_at"]?.text.flatMap(Timestamp.date(from:)) else { return nil }
            return SourceFile(url: URL(filePath: path), byteCount: size, modifiedAt: modified, sha256: row["sha256"]?.text, recordedAt: recorded)
        }
    }

    func addModule(name: String, guestPath: String, filePath: String) throws {
        try connection.query("INSERT INTO module (variant_id, name, guest_path, file_path) VALUES (1, ?, ?, ?);", [.text(name), .text(guestPath), .text(filePath)])
    }

    func removeModule(_ id: Int64) throws { try connection.query("DELETE FROM module WHERE id = ? AND guest_path IS NOT NULL;", [.integer(id)]) }

    /// Puts new, empty rows in place of the main release's modules, because its game file is another one now.
    /// The earlier rows stay, and `identify` brings them back when the same executable returns.
    func gameChanged() throws {
        try connection.transaction {
            let rows = try connection.query("SELECT id, name, guest_path, file_path, code_identity FROM module WHERE is_current = 1 AND variant_id = 1;")
            for row in rows {
                guard let id = row["id"], row["code_identity"]?.text != nil else { continue }
                try connection.query("UPDATE module SET is_current = 0 WHERE id = ?;", [id])
                try connection.query("INSERT INTO module (variant_id, name, guest_path, file_path) VALUES (1, ?, ?, ?);", [row["name"] ?? .null, row["guest_path"] ?? .null, row["file_path"] ?? .null])
            }
        }
    }

    /// Ties a module to the code it holds, and returns the row to use from now on.
    private func identify(_ id: Int64, as identity: String) throws -> Int64 {
        guard let row = try connection.query("SELECT * FROM module WHERE id = ?;", [.integer(id)]).first, let release = row["variant_id"], let name = row["name"] else {
            throw AppError(title: "The module is not in the project any more", explanation: "It was removed while it was read.", suggestion: "Try again.")
        }
        let known = row["code_identity"]?.text
        guard known != identity else { return id }
        let earlier = try connection.query("SELECT id FROM module WHERE variant_id = ? AND name = ? AND code_identity = ?;", [release, name, .text(identity)]).first?["id"]?.integer
        guard known != nil || earlier != nil else {
            try connection.query("UPDATE module SET code_identity = ? WHERE id = ?;", [.text(identity), .integer(id)])
            return id
        }
        if known == nil, let earlier {
            // Keeps what was added while the code was not known yet.
            for table in ["hint", "hook", "note", "evidence", "profile"] {
                try connection.query("UPDATE OR IGNORE \(table) SET module_id = ? WHERE module_id = ?;", [.integer(earlier), .integer(id)])
            }
            try connection.query("DELETE FROM module WHERE id = ?;", [.integer(id)])
        } else {
            try connection.query("UPDATE module SET is_current = 0 WHERE id = ?;", [.integer(id)])
        }
        if let earlier {
            try connection.query("UPDATE module SET is_current = 1, guest_path = ?, file_path = ? WHERE id = ?;", [row["guest_path"] ?? .null, row["file_path"] ?? .null, .integer(earlier)])
            return earlier
        }
        try connection.query("INSERT INTO module (variant_id, name, guest_path, file_path, code_identity) VALUES (?, ?, ?, ?, ?);",
                             [release, name, row["guest_path"] ?? .null, row["file_path"] ?? .null, .text(identity)])
        return try connection.query("SELECT last_insert_rowid() AS id;").first?["id"]?.integer ?? id
    }

    @discardableResult
    func save(_ info: ExecutableInfo, module: Int64) throws -> Int64 {
        let json = String(decoding: try JSONEncoder().encode(info), as: UTF8.self)
        return try connection.transaction {
            let id = try identify(module, as: info.codeIdentity)
            try connection.query("UPDATE module SET info = ?, analyzed_at = ? WHERE id = ?;", [.text(json), .text(Timestamp.string(from: .now)), .integer(id)])
            return id
        }
    }

    private func module(_ row: SQLiteConnection.Row) -> GameModule? {
        guard let id = row["id"]?.integer, let release = row["variant_id"]?.integer, let name = row["name"]?.text else { return nil }
        var functions: FunctionSummary?
        if let count = row["function_count"]?.integer, let reported = row["reported_count"]?.integer, let at = row["functions_at"]?.text.flatMap(Timestamp.date(from:)), let stamp = row["functions_stamp"]?.text {
            functions = FunctionSummary(count: Int(count), reported: Int(reported), importedAt: at, sdkVersion: row["functions_sdk"]?.text, stamp: stamp)
        }
        return GameModule(
            id: id, releaseID: release, name: name, guestPath: row["guest_path"]?.text, filePath: row["file_path"]?.text,
            info: row["info"]?.text.flatMap { try? JSONDecoder().decode(ExecutableInfo.self, from: Data($0.utf8)) },
            analyzedAt: row["analyzed_at"]?.text.flatMap(Timestamp.date(from:)), functions: functions
        )
    }

    // MARK: Functions

    /// Replaces the function list of a module. Notes, hints and test results are kept, because they are stored by address.
    @discardableResult
    func save(_ batch: FunctionBatch, module: Int64) throws -> Int64 {
        try connection.transaction {
            let id = try batch.codeIdentity.map { try identify(module, as: $0) } ?? module
            try connection.query("DELETE FROM function WHERE module_id = ?;", [.integer(id)])
            try connection.query("DELETE FROM function_call WHERE module_id = ?;", [.integer(id)])
            func list(_ items: [String]) -> SQLiteValue { items.isEmpty ? .null : .text(items.joined(separator: " ")) }
            try connection.insert("""
                INSERT INTO function (module_id, address, name, instructions, file, first_line, last_line, imports, unresolved, untranslated, digest) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """, rows: batch.functions.lazy.map { item in [
                    .integer(id), .integer(Int64(item.address)), .text(item.name), SQLiteValue(item.instructions), SQLiteValue(item.file), SQLiteValue(item.firstLine),
                    SQLiteValue(item.lastLine), list(item.imports), list(item.unresolved), list(item.untranslated), SQLiteValue(item.digest),
                ] })
            try connection.insert("INSERT OR IGNORE INTO function_call (module_id, callee, caller) VALUES (?, ?, ?);",
                                  rows: batch.calls.lazy.map { [.integer(id), .integer(Int64($0.callee)), .integer(Int64($0.caller))] })
            try connection.query("UPDATE module SET function_count = ?, reported_count = ?, functions_at = ?, functions_sdk = ?, functions_stamp = ? WHERE id = ?;", [
                SQLiteValue(batch.functions.count), SQLiteValue(batch.reported), .text(Timestamp.string(from: .now)), SQLiteValue(batch.sdkVersion), .text(batch.stamp), .integer(id),
            ])
            return id
        }
    }

    func functions(module: Int64) throws -> [GameFunction] {
        func list(_ value: SQLiteValue) -> [String] { value.text?.split(separator: " ").map(String.init) ?? [] }
        return try connection.read("""
            SELECT address, name, instructions, file, first_line, last_line, imports, unresolved, untranslated, digest FROM function WHERE module_id = ? ORDER BY address;
            """, [.integer(module)]) { row in
                var item = GameFunction(address: UInt32(truncatingIfNeeded: row[0].integer ?? 0), name: row[1].text ?? "")
                item.instructions = row[2].integer.map(Int.init)
                item.file = row[3].text
                item.firstLine = row[4].integer.map(Int.init)
                item.lastLine = row[5].integer.map(Int.init)
                item.imports = list(row[6])
                item.unresolved = list(row[7])
                item.untranslated = list(row[8])
                item.digest = row[9].text
                return item
            }
    }

    func callers(of address: UInt32, module: Int64) throws -> [UInt32] {
        try connection.read("SELECT caller FROM function_call WHERE module_id = ? AND callee = ? ORDER BY caller;", [.integer(module), .integer(Int64(address))]) { UInt32(truncatingIfNeeded: $0[0].integer ?? 0) }
    }

    func callees(of address: UInt32, module: Int64) throws -> [UInt32] {
        try connection.read("SELECT callee FROM function_call WHERE module_id = ? AND caller = ? ORDER BY callee;", [.integer(module), .integer(Int64(address))]) { UInt32(truncatingIfNeeded: $0[0].integer ?? 0) }
    }

    // MARK: Hints, hooks and profiles

    func hints(module: Int64) throws -> [FunctionHint] {
        try connection.query("SELECT * FROM hint WHERE module_id = ? ORDER BY address;", [.integer(module)]).compactMap { row in
            row["address"]?.integer.map {
                FunctionHint(address: UInt32(truncatingIfNeeded: $0), name: row["name"]?.text, size: row["size"]?.integer.map(Int.init), reason: row["reason"]?.text ?? "", profile: row["profile"]?.text)
            }
        }
    }

    func save(_ hints: [FunctionHint], module: Int64) throws {
        try connection.transaction { try insert(hints, module: module) }
    }

    private func insert(_ hints: [FunctionHint], module: Int64) throws {
        try connection.insert("INSERT OR REPLACE INTO hint (module_id, address, name, size, reason, profile) VALUES (?, ?, ?, ?, ?, ?);",
                              rows: hints.map { [.integer(module), .integer(Int64($0.address)), SQLiteValue($0.name), SQLiteValue($0.size), .text($0.reason), SQLiteValue($0.profile)] })
    }

    func removeHint(_ address: UInt32, module: Int64) throws {
        try connection.query("DELETE FROM hint WHERE module_id = ? AND address = ?;", [.integer(module), .integer(Int64(address))])
    }

    func apply(_ profile: GameProfile, hints: [FunctionHint], json: String, module: Int64) throws {
        try connection.transaction {
            try insert(hints, module: module)
            try connection.query("INSERT OR REPLACE INTO profile (module_id, name, json, applied_at) VALUES (?, ?, ?, ?);",
                                 [.integer(module), .text(profile.name), .text(json), .text(Timestamp.string(from: .now))])
        }
    }

    func appliedProfiles(module: Int64) throws -> [GameProfile] {
        try connection.query("SELECT json FROM profile WHERE module_id = ? ORDER BY id;", [.integer(module)]).compactMap { row in
            row["json"]?.text.flatMap { try? GameProfile.parse(Data($0.utf8)) }
        }
    }

    /// Takes back the hints that a profile added. Hints that were added by hand stay.
    func removeProfile(_ name: String, module: Int64) throws {
        try connection.transaction {
            try connection.query("DELETE FROM hint WHERE module_id = ? AND profile = ?;", [.integer(module), .text(name)])
            try connection.query("DELETE FROM profile WHERE module_id = ? AND name = ?;", [.integer(module), .text(name)])
        }
    }

    func add(_ hook: HookRecord) throws {
        try connection.query("INSERT INTO hook (module_id, address, name, template, file, created_at) VALUES (?, ?, ?, ?, ?, ?);", [
            .integer(hook.moduleID), .integer(Int64(hook.address)), .text(hook.name), .text(hook.template), .text(hook.file), .text(Timestamp.string(from: hook.createdAt)),
        ])
    }

    func hooks() throws -> [HookRecord] {
        try connection.query("SELECT * FROM hook ORDER BY id;").compactMap { row in
            guard let module = row["module_id"]?.integer, let address = row["address"]?.integer, let name = row["name"]?.text, let template = row["template"]?.text,
                  let file = row["file"]?.text, let at = row["created_at"]?.text.flatMap(Timestamp.date(from:)) else { return nil }
            return HookRecord(moduleID: module, address: UInt32(truncatingIfNeeded: address), name: name, template: template, file: file, createdAt: at)
        }
    }

    /// Forgets a hook that the person removed from the sources.
    func removeHook(_ name: String, module: Int64) throws {
        try connection.query("DELETE FROM hook WHERE module_id = ? AND name = ?;", [.integer(module), .text(name)])
    }

    // MARK: Notes and test results

    func notes() throws -> [Subject: String] {
        var result: [Subject: String] = [:]
        for row in try connection.query("SELECT * FROM note;") {
            if let subject = subject(row), let text = row["text"]?.text { result[subject] = text }
        }
        return result
    }

    /// An empty text removes the note.
    func setNote(_ text: String, for subject: Subject) throws {
        let module = subject.moduleID.map(SQLiteValue.integer) ?? .null
        try connection.transaction {
            try connection.query("DELETE FROM note WHERE kind = ? AND module_id IS ? AND key = ?;", [.text(subject.kind.rawValue), module, .text(subject.key)])
            guard !text.isEmpty else { return }
            try connection.query("INSERT INTO note (kind, module_id, key, text, updated_at) VALUES (?, ?, ?, ?, ?);",
                                 [.text(subject.kind.rawValue), module, .text(subject.key), .text(text), .text(Timestamp.string(from: .now))])
        }
    }

    /// Oldest first.
    func evidence() throws -> [Evidence] {
        try connection.query("SELECT * FROM evidence ORDER BY id;").compactMap { row in
            guard let id = row["id"]?.integer, let subject = subject(row), let at = row["at"]?.text.flatMap(Timestamp.date(from:)) else { return nil }
            return Evidence(id: id, subject: subject, at: at, passed: row["passed"]?.integer == 1, method: row["method"]?.text ?? "", result: row["result"]?.text ?? "",
                            sdkVersion: row["sdk_version"]?.text, buildRunID: row["build_run_id"]?.text.flatMap(UUID.init(uuidString:)), codeDigest: row["code_digest"]?.text)
        }
    }

    func add(_ draft: EvidenceDraft, for subject: Subject, sdkVersion: String?, build: UUID?, codeDigest: String?) throws {
        try connection.query("INSERT INTO evidence (kind, module_id, key, at, passed, method, result, sdk_version, build_run_id, code_digest) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);", [
            .text(subject.kind.rawValue), subject.moduleID.map(SQLiteValue.integer) ?? .null, .text(subject.key), .text(Timestamp.string(from: .now)), .integer(draft.passed ? 1 : 0),
            .text(draft.method), .text(draft.result), SQLiteValue(sdkVersion), SQLiteValue(build?.uuidString), SQLiteValue(codeDigest),
        ])
    }

    func removeEvidence(_ id: Int64) throws { try connection.query("DELETE FROM evidence WHERE id = ?;", [.integer(id)]) }

    private func subject(_ row: SQLiteConnection.Row) -> Subject? {
        guard let kind = row["kind"]?.text.flatMap(Subject.Kind.init(rawValue:)), let key = row["key"]?.text else { return nil }
        return Subject(kind: kind, moduleID: row["module_id"]?.integer, key: key)
    }
}
