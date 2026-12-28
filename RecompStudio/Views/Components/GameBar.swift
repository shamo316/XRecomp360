import RecompStudioCore
import SwiftUI

/// Says at the top of a page which game it is about, and changes it for all of these pages.
struct GameBar: View {
    @Environment(AppModel.self) private var model

    private var selection: Binding<UUID?> {
        Binding(get: { model.dashboard.project?.id }, set: { if let id = $0, id != model.dashboard.project?.id { model.makeActive(id) } })
    }

    var body: some View {
        if !model.projects.all.isEmpty {
            HStack(spacing: 12) {
                Picker("Game", selection: selection) {
                    if model.dashboard.project == nil { Text("Choose a game").tag(UUID?.none) }
                    ForEach(model.projects.byName) { Text(model.projects.label($0)).tag(UUID?.some($0.id)) }
                }
                .frame(maxWidth: 420, alignment: .leading)
                .disabled(model.recompiler.isBusy)
                .accessibilityIdentifier("game.picker")
                Spacer(minLength: 0)
                Text(model.recompiler.isBusy ? "It can be changed when the running tool ends." : "All Step by Step pages show this game.")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
        }
    }
}
