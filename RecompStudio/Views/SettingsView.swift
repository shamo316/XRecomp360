import RecompStudioCore
import SwiftUI

/// Used in the sidebar and in the Settings window.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $settings.appearance) {
                    ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            UpdateSettings(updates: model.updates)
            Section {
                if settings.chosenProjectsFolder == nil {
                    PathField(title: "Default folder", url: settings.projectsFolder, choose: { settings.chooseProjectsFolder() })
                } else {
                    PathField(title: "Default folder", url: settings.projectsFolder, clearLabel: "Use the standard folder",
                              clear: { settings.setProjectsFolder(nil) }, choose: { settings.chooseProjectsFolder() })
                }
            } header: {
                Text("Projects")
            } footer: {
                Text("New projects start here. Existing projects are not moved.").foregroundStyle(.secondary)
            }
            Section {
                PathField(title: "Extra tools folder", url: settings.toolsFolder, placeholder: "None", clearLabel: "Use no extra folder",
                          clear: { model.recompiler.setToolsFolder(nil) }, choose: { model.recompiler.chooseToolsFolder() })
                ForEach(model.recompiler.sdks) { sdk in
                    LabeledContent(sdk.label) {
                        VStack(alignment: .trailing) {
                            Text(sdk.kind.title)
                            Text(sdk.folder.path).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                            HStack {
                                Button("Show in Finder") { model.showInFinder(sdk.folder) }
                                Button("Remove from List") { model.recompiler.remove(sdk) }
                                    .help("The files stay where they are.")
                            }
                        }
                    }
                }
                Button("Set Up ReXGlue…") { model.recompiler.openSetup() }
            } header: {
                Text("Tools and SDKs")
            } footer: {
                Text("XRecomp360 looks for CMake, Ninja and Git in the extra folder first, then in \(ToolFinder.standardFolders.map(\.path).joined(separator: ", ")).").foregroundStyle(.secondary)
            }
            .disabled(model.recompiler.isBusy)
            Section("Logging") {
                Picker("Record", selection: $settings.logLevel) {
                    ForEach(LogLevel.allCases) { level in
                        Text(level == .debug ? "Everything" : level == .error ? "Errors only" : "\(level.rawValue.capitalized) and above").tag(level)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task { await model.recompiler.refreshTools() }
    }
}
