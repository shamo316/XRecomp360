import Foundation

/// The identity of an original game file, recorded when the person chose it.
public struct SourceFile: Sendable, Equatable {
    public var url: URL
    public var byteCount: Int64
    public var modifiedAt: Date
    /// `nil` for a package or disc image, which can be too large to read each time.
    public var sha256: String?
    public var recordedAt: Date

    public init(url: URL, byteCount: Int64, modifiedAt: Date, sha256: String?, recordedAt: Date) {
        self.url = url
        self.byteCount = byteCount
        self.modifiedAt = modifiedAt
        self.sha256 = sha256
        self.recordedAt = recordedAt
    }

    /// Compares content when both checksums are known, otherwise size and modification date.
    public func matches(_ other: SourceFile) -> Bool {
        guard byteCount == other.byteCount else { return false }
        if let sha256, let otherHash = other.sha256 { return sha256 == otherHash }
        return modifiedAt == other.modifiedAt
    }
}

/// The result of comparing the recorded file with the file on disk.
public enum SourceStatus: Sendable, Equatable {
    case notChosen
    case missing(URL)
    case unreadable(URL, reason: String)
    case unchanged(SourceFile)
    case changed(recorded: SourceFile, current: SourceFile)
}

/// A check that reads file attributes only, for lists. It cannot prove the content is unchanged.
public enum SourcePresence: Sendable, Equatable {
    case notChosen
    case present
    case missing
    case changed

    public var label: String {
        switch self {
        case .notChosen: "Not chosen"
        case .present: "File present"
        case .missing: "File missing"
        case .changed: "File changed"
        }
    }
}
