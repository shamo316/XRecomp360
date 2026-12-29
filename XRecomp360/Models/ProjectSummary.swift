import Foundation

/// One row of the project list.
public struct ProjectSummary: Identifiable, Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case ready(SourcePresence)
        /// The project folder or its database could not be opened.
        case unavailable(reason: String)
    }

    public let id: UUID
    public var displayName: String
    public var folder: URL
    public var lastOpenedAt: Date?
    public var state: State
    /// The version of its last package. `nil` when there is none.
    public var made: GameVersion?

    public var statusLabel: String {
        switch state {
        case .ready(let presence): presence.label
        case .unavailable: "Project unavailable"
        }
    }
}
