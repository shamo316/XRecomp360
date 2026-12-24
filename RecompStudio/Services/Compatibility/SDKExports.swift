import Foundation

/// The console functions that one SDK release exports, and what its source has for each. See `tools/make_sdk_exports.py`.
public struct SDKExports: Sendable {
    public struct Entry: Sendable, Equatable {
        public var library: String
        public var ordinal: Int
        public var name: String
        public var state: ExportState
        public var category: CompatibilityCategory
        public var file: String?
    }

    public let version: String
    public let commit: String
    private let byName: [String: Entry]

    /// `nil` when the app has no list for this exact release.
    public static func load(version: String?, commit: String?) -> SDKExports? {
        guard let version, version.wholeMatch(of: /[0-9.]+/) != nil,
              let data = try? Data(contentsOf: AppData.folder.appending(path: "exports/\(version).json")), let exports = try? SDKExports(data) else { return nil }
        return commit == nil || commit == exports.commit ? exports : nil
    }

    init(_ data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let version = root["sdk_version"] as? String, let commit = root["sdk_commit"] as? String,
              let libraries = root["libraries"] as? [String: [[Any]]] else { throw CocoaError(.fileReadCorruptFile) }
        self.version = version
        self.commit = commit
        var entries: [String: Entry] = [:]
        for (library, rows) in libraries {
            for row in rows {
                guard row.count == 5, let ordinal = row[0] as? Int, let name = row[1] as? String, let state = (row[2] as? String).flatMap(ExportState.init(rawValue:)),
                      let category = (row[3] as? String).flatMap(CompatibilityCategory.init(rawValue:)) else { throw CocoaError(.fileReadCorruptFile) }
                entries[name] = Entry(library: library, ordinal: ordinal, name: name, state: state, category: category, file: row[4] as? String)
            }
        }
        byName = entries
    }

    public var count: Int { byName.count }
    public subscript(name: String) -> Entry? { byName[name] }
}
