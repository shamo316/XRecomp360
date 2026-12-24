import RecompStudioCore
import SwiftUI

struct StatTile: View {
    let title: String
    let value: Availability<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            switch value {
            case .available(let text):
                Text(text).font(.title2.weight(.semibold)).monospacedDigit()
            case .unavailable(let reason):
                Text(reason).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
        .background(.background.secondary, in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}
