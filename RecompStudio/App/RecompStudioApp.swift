import SwiftUI

@main
struct RecompStudioApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel(environment: AppEnvironment())

    var body: some Scene {
        Window("XRecomp360", id: "main") {
            RootView()
                .environment(model)
                .preferredColorScheme(model.settings.appearance.colorScheme)
                .frame(minWidth: 900, minHeight: 560)
                .task {
                    delegate.recompiler = model.recompiler
                    delegate.setup = model.ps5.setup
                    await model.start()
                }
        }
        .defaultSize(width: 1_100, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Project…") { model.newProject() }
                    .keyboardShortcut("n")
                    .disabled(!model.canStartCommand)
                Button("Open Existing Project…") { model.openExistingProject() }
                    .keyboardShortcut("o")
                    .disabled(!model.canStartCommand)
                Button("Import ReXGlue Project…") { model.importProject() }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                    .disabled(!model.canStartCommand)
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { model.updates.check() }.disabled(!model.updates.canCheck)
            }
            CommandGroup(before: .sidebar) {
                ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, section in
                    Button(section.title) { model.section = section }
                        .keyboardShortcut(KeyEquivalent(Character("\((index + 1) % 10)")))
                }
                Divider()
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .preferredColorScheme(model.settings.appearance.colorScheme)
                .frame(width: 520, height: 340)
        }
    }
}
