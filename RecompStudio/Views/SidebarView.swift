import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: Binding(get: { model.section }, set: { if let section = $0 { model.section = section } })) {
            row(.makePackage)
            row(.queue).badge(model.queue.queue.open)
            DisclosureGroup(isExpanded: $model.showsSteps) {
                ForEach(AppSection.stepByStep) { row($0) }
            } label: {
                Label("Step by Step", systemImage: "list.number")
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    .onTapGesture { withAnimation { model.showsSteps.toggle() } }
                    .accessibilityAddTraits(.isButton).accessibilityIdentifier("sidebar.steps")
            }
            Section("App") {
                row(.logs)
                row(.settings)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("XRecomp360").font(.callout.weight(.semibold)).accessibilityIdentifier("sidebar.name")
                Text("V\(Bundle.main.appVersion)")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityLabel("Version \(Bundle.main.appVersion)").accessibilityIdentifier("sidebar.version")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
        .alwaysVisibleSidebar()
        .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
    }

    private func row(_ section: AppSection) -> some View {
        Label(section.title, systemImage: section.symbol)
            .foregroundStyle(section.plan == nil ? .primary : .secondary)
            .badge(section.plan == nil ? nil : Text("Later"))
            .tag(section)
            .accessibilityIdentifier("sidebar.\(section.rawValue)")
    }
}
