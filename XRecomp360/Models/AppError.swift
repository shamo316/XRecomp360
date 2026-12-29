import Foundation

/// An error written for the person using the app.
public struct AppError: LocalizedError, Sendable, Equatable {
    public var title: String
    public var explanation: String
    public var suggestion: String
    public var details: String?

    public init(title: String, explanation: String, suggestion: String, details: String? = nil) {
        self.title = title
        self.explanation = explanation
        self.suggestion = suggestion
        self.details = details
    }

    public var errorDescription: String? { title }
    public var failureReason: String? { explanation }
    public var recoverySuggestion: String? { suggestion }

    /// Keeps an `AppError` as it is, and describes any other error.
    public static func wrap(_ error: any Error, title: String, suggestion: String) -> AppError {
        if let known = error as? AppError { return known }
        return AppError(
            title: title,
            explanation: error.localizedDescription,
            suggestion: suggestion,
            details: String(reflecting: error)
        )
    }
}
