import Foundation

/// A value the app either has, or does not have for a stated reason.
/// Missing values are shown as text and never as zero.
public enum Availability<Value: Sendable>: Sendable {
    case available(Value)
    case unavailable(reason: String)

    public var value: Value? {
        if case .available(let value) = self { return value }
        return nil
    }
}

extension Availability: Equatable where Value: Equatable {}
