import RecompStudioCore
import SwiftUI

struct StatusBadge: View {
    enum Tone { case good, neutral, warning, error }
    let text: String
    let tone: Tone

    var body: some View {
        Label(text, systemImage: symbol)
            .foregroundStyle(color)
            .labelStyle(.titleAndIcon)
    }

    private var symbol: String {
        switch tone {
        case .good: "checkmark.circle"
        case .neutral: "minus.circle"
        case .warning: "exclamationmark.triangle"
        case .error: "xmark.octagon"
        }
    }

    private var color: Color {
        switch tone {
        case .good: .green
        case .neutral: .secondary
        case .warning: .orange
        case .error: .red
        }
    }
}

extension ProjectSummary {
    var statusTone: StatusBadge.Tone {
        switch state {
        case .ready(.present): .good
        case .ready(.notChosen): .neutral
        case .ready(.missing), .ready(.changed): .warning
        case .unavailable: .error
        }
    }
}
