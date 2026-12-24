import SwiftUI

/// A chosen location with its buttons.
struct PathField: View {
    let title: String
    let url: URL?
    var placeholder = "Not chosen"
    var clearLabel = "Clear"
    var clear: (@MainActor () -> Void)?
    var choose: (@MainActor () -> Void)?

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Text(url?.path ?? placeholder)
                    .foregroundStyle(url == nil ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(url?.path ?? placeholder)
                    .textSelection(.enabled)
                if let clear, url != nil {
                    Button(action: clear) { Image(systemName: "arrow.uturn.backward.circle") }
                        .buttonStyle(.borderless)
                        .help(clearLabel)
                        .accessibilityLabel("\(clearLabel): \(title)")
                }
                if let choose {
                    Button("Choose…", action: choose).accessibilityLabel("Choose \(title)")
                }
            }
        }
    }
}
