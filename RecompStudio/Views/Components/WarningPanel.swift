import RecompStudioCore
import SwiftUI

/// A message panel with optional buttons.
struct WarningPanel<Actions: View>: View {
    let message: String
    var isError = false
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isError ? .red : .orange)
                .accessibilityLabel(isError ? "Error" : "Warning")
            Text(message)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
        .padding(12)
        .background((isError ? Color.red : .orange).opacity(0.1), in: .rect(cornerRadius: 8))
    }
}

extension WarningPanel where Actions == EmptyView {
    init(message: String, isError: Bool = false) {
        self.init(message: message, isError: isError) { EmptyView() }
    }

    init(error: AppError) {
        self.init(message: "\(error.title). \(error.explanation) \(error.suggestion)", isError: true)
    }
}
