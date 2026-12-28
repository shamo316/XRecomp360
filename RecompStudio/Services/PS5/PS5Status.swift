import Foundation

/// How far one part of the PS5 backend is. Only a passed test on a console gives the last two.
public enum PS5AreaStatus: String, Sendable, Codable, CaseIterable {
    case missing, written, compiles
    case partlyTested = "partly tested on hardware"
    case testedOnHardware = "tested on hardware"

    public var title: String {
        switch self {
        case .missing: "Missing"
        case .written: "Written, not compiled"
        case .compiles: "Compiles, not tested"
        case .partlyTested: "Partly tested on a PS5"
        case .testedOnHardware: "Tested on a PS5"
        }
    }
}

/// A recorded test on a console.
public struct PS5HardwareTest: Sendable, Equatable, Codable {
    public var date: String
    public var console: String
    public var systemVersion: String
    public var build: String
    public var passed: Bool
    public var result: String

    enum CodingKeys: String, CodingKey {
        case date, console, build, passed, result
        case systemVersion = "system_version"
    }

    var isComplete: Bool {
        date.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil && [console, systemVersion, build, result].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

public struct PS5Area: Identifiable, Sendable, Equatable {
    public var id: String
    public var title: String
    /// Where ReXGlue has a place for it.
    public var interface: String
    /// What the PS5 side has to do.
    public var work: String
    public var sdkChange: String
    public var status: PS5AreaStatus = .missing
    public var note: String?
    /// Oldest first.
    public var tests: [PS5HardwareTest] = []
}

/// Something that was shown on another system. It never counts as PS5 progress.
public struct PS5Elsewhere: Sendable, Equatable, Codable {
    public var title: String
    public var platform: String
    public var date: String
    public var result: String
}

/// Every area that a PS5 backend needs for one ReXGlue release. An area is missing unless the backend's own status file says otherwise.
public struct PS5Overview: Sendable, Equatable {
    public static let fileName = "ps5-status.json"

    public var sdkVersion: String
    public var sdkCommit: String
    public var areas: [PS5Area]
    public var elsewhere: [PS5Elsewhere]

    public func count(_ status: PS5AreaStatus) -> Int { areas.count { $0.status == status } }

    /// `backend` is the folder of the PS5 backend, or `nil` when there is none.
    public static func load(version: String = SDKCatalog.current.version, backend: URL?) throws -> PS5Overview {
        var overview = try parse(Data(contentsOf: AppData.folder.appending(path: "ps5/\(version).json")))
        if let backend { try overview.apply(readStatus(in: backend)) }
        return overview
    }

    private static func readStatus(in backend: URL) throws -> Data {
        let file = backend.appending(path: fileName)
        do {
            guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 1_000_000 else { throw refused("\(file.path) is too large for a status file.") }
            return try Data(contentsOf: file)
        } catch let error as AppError {
            throw error
        } catch {
            throw AppError(title: "The PS5 backend status could not be read", explanation: "There is no readable \(fileName) in \(backend.path).", suggestion: "Choose the folder of the PS5 backend. Until then every area counts as missing.", details: error.localizedDescription)
        }
    }

    static func parse(_ data: Data) throws -> PS5Overview {
        struct File: Decodable {
            struct Area: Decodable { var id, title, interface, work, sdk_change: String }
            var sdk_version, sdk_commit: String
            var areas: [Area]
            var elsewhere: [PS5Elsewhere]
        }
        let file = try JSONDecoder().decode(File.self, from: data)
        return PS5Overview(sdkVersion: file.sdk_version, sdkCommit: file.sdk_commit, areas: file.areas.map { PS5Area(id: $0.id, title: $0.title, interface: $0.interface, work: $0.work, sdkChange: $0.sdk_change) }, elsewhere: file.elsewhere)
    }

    /// Refuses the whole file when one entry is wrong, so that a claim without a test is never shown.
    mutating func apply(_ data: Data) throws {
        struct File: Decodable {
            struct Area: Decodable {
                var status: PS5AreaStatus
                var note: String?
                var tests: [PS5HardwareTest]?
            }
            var format: Int
            var sdk_version: String
            var areas: [String: Area]
        }
        let file: File
        do { file = try JSONDecoder().decode(File.self, from: data) } catch {
            throw Self.refused("It does not have the expected form.", details: String(describing: error))
        }
        guard file.format == 1 else { throw Self.refused("It has format \(file.format), and this version of the app reads format 1.") }
        guard file.sdk_version == sdkVersion else { throw Self.refused("It is for ReXGlue \(file.sdk_version), and the areas here are for \(sdkVersion).") }
        var changed = areas
        for (id, entry) in file.areas.sorted(by: { $0.key < $1.key }) {
            guard let index = changed.firstIndex(where: { $0.id == id }) else { throw Self.refused("It names an area “\(id)” that the app does not know.") }
            let tests = (entry.tests ?? []).enumerated().sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }.map(\.element)
            guard tests.allSatisfy(\.isComplete) else { throw Self.refused("A test for \(changed[index].title) lacks its date, console, system version, build or result.") }
            if [.partlyTested, .testedOnHardware].contains(entry.status), tests.last?.passed != true {
                throw Self.refused("It calls \(changed[index].title) \(entry.status.rawValue), but its latest recorded test did not pass or there is none.")
            }
            changed[index].status = entry.status
            changed[index].note = entry.note
            changed[index].tests = tests
        }
        areas = changed
    }

    private static func refused(_ explanation: String, details: String? = nil) -> AppError {
        AppError(title: "The PS5 backend status was not used", explanation: explanation, suggestion: "Correct \(fileName) in the backend folder. Until then every area counts as missing.", details: details)
    }
}
