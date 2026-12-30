import XRecomp360Core
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        @Bindable var recompiler = model.recompiler
        @Bindable var analyzer = model.analyzer
        NavigationSplitView {
            SidebarView()
        } detail: {
            VStack(spacing: 0) {
                if model.section.showsGame { GameBar() }
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .safeAreaInset(edge: .top, spacing: 0) { UpdateBanner(updates: model.updates) }
            // Without a smallest size of zero, a page with a long text asks for the height that the text has in the narrowest column.
            // The split view then becomes many times as high as the window, and the page and the sidebar are out of sight.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            .navigationTitle(model.section.title)
            .navigationSubtitle(model.section.showsGame ? model.dashboard.project?.displayName ?? "No game chosen" : "")
        }
        .sheet(item: $model.editor) { editor in
            ProjectEditorView(editor: editor)
        }
        .sheet(item: Binding(get: { model.sending.update }, set: { if $0 == nil { model.sending.close() } })) { SendUpdateView(model: model.sending, update: $0) }
        .sheet(isPresented: $recompiler.isSettingUpSDK) { SDKSetupView(recompiler: recompiler) }
        .sheet(item: $analyzer.sheet) { AnalyzerSheet(sheet: $0, analyzer: analyzer) }
        .confirmationDialog(
            "This folder has several manifests",
            isPresented: Binding(get: { !model.manifestChoices.isEmpty }, set: { if !$0 { model.manifestChoices = [] } })
        ) {
            ForEach(model.manifestChoices, id: \.self) { url in
                Button(url.lastPathComponent) { model.importManifest(url) }
            }
        } message: {
            Text("Choose the one to import.")
        }
        .alert(
            model.error?.title ?? "",
            isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } }),
            presenting: model.error
        ) { error in
            Button("OK") {}
            if let details = error.details {
                Button("Copy Details") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("\(error.title)\n\(error.explanation)\n\(details)", forType: .string)
                }
            }
        } message: { error in
            Text("\(error.explanation)\n\n\(error.suggestion)")
        }
    }

    @ViewBuilder private var content: some View {
        switch model.section {
        case .makePackage: MakePackageView()
        case .queue: QueueView()
        case .gameUpdates: GameUpdatesView()
        case .dashboard: DashboardView()
        case .projects: ProjectsView()
        case .recompiler: RecompilerView()
        case .logs: LogsView()
        case .settings: SettingsView()
        case .gameAnalyzer: AnalyzerView()
        case .compatibility: CompatibilityView()
        case .ps5Builder: PS5View()
        case .runtime:
            if let plan = model.section.plan { NotBuiltYetView(section: model.section, plan: plan) }
        }
    }
}
