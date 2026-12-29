import SwiftUI

/// Shown for a section that does not work yet. It has no buttons.
struct NotBuiltYetView: View {
    let section: AppSection
    let plan: SectionPlan

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 16) {
                    Image(systemName: section.symbol)
                        .font(.system(size: 34))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Not built yet").font(.title2.weight(.semibold))
                        Text("Planned for \(plan.phase)").foregroundStyle(.secondary)
                    }
                }
                Text(plan.summary).font(.title3)
                VStack(alignment: .leading, spacing: 8) {
                    Text("This section will cover:").font(.headline)
                    ForEach(plan.items, id: \.self) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").accessibilityHidden(true)
                            Text(item)
                        }
                    }
                }
                Label(plan.note, systemImage: "info.circle")
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
