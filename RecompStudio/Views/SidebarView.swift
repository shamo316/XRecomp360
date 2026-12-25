import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List(selection: Binding(get: { model.section }, set: { if let section = $0 { model.section = section } })) {
            row(.makePackage)
            Section("Step by Step") { ForEach(AppSection.stepByStep) { row($0) } }
            Section("App") {
                row(.logs)
                row(.settings)
            }
        }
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
