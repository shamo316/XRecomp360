import XRecomp360Core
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
            ConsoleSettings(settings: settings)
            StorageSettings()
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

/// The same address as in the sheet of Send to PS5.
private struct ConsoleSettings: View {
    @Bindable var settings: SettingsModel

    var body: some View {
        Section {
            TextField("Address", text: $settings.consoleHost).accessibilityIdentifier("settings.ps5.address")
            TextField("Port", value: $settings.consolePort, format: .number.grouping(.never)).accessibilityIdentifier("settings.ps5.port")
        } header: {
            Text("Send to PS5")
        } footer: {
            Text("For small game updates over FTP. NASPkg uses port \(ConsoleAddress.standardPort, format: .number.grouping(.never)). The FTP program shows its address. It stays on this Mac and is never written to the logs.").foregroundStyle(.secondary)
        }
    }
}

/// One button that removes what finished games no longer need.
private struct StorageSettings: View {
    @Environment(AppModel.self) private var model
    /// What was found, while the person is asked about it.
    @State private var found: AppModel.Cleanup?
    @State private var isWorking = false
    @State private var removed: Int64?

    var body: some View {
        Section {
            LabeledContent {
                HStack {
                    if isWorking { ProgressView().controlSize(.small) }
                    Button("Clean Up…") { look() }
                        .disabled(isWorking || isWaiting)
                        .help(isWaiting && !isWorking ? "Wait until no game is being made or waits in the queue." : "Shows the games and sizes first.")
                        .accessibilityIdentifier("settings.cleanUp")
                }
            } label: {
                Text("Files of finished games")
                if let removed { Text("\(removed.formatted(.byteCount(style: .file))) removed. Your .pkg files are untouched.") }
            }
        } header: {
            Text("Clean up")
        } footer: {
            Text("Finished games leave files here that XRecomp360 only needs while it makes a .pkg. This removes them. Your .pkg files, disc images, add-ons, settings and logs stay, and you can make a game again at any time.")
                .foregroundStyle(.secondary)
        }
        .alert(
            found.map { $0.projects.isEmpty ? "There is nothing to clean up" : "Free up to \($0.bytes.formatted(.byteCount(style: .file)))?" } ?? "",
            isPresented: Binding(get: { found != nil }, set: { if !$0 { found = nil } }),
            presenting: found
        ) { cleanup in
            if cleanup.projects.isEmpty { Button("OK") {} } else {
                Button("Clean Up", role: .destructive) { remove(cleanup) }
                Button("Cancel", role: .cancel) {}
            }
        } message: { Text(explain($0)) }
    }

    private var isWaiting: Bool { model.recompiler.isBusy || !model.queue.queue.next.isEmpty }

    private func look() {
        isWorking = true
        removed = nil
        Task {
            found = await model.findLeftovers()
            isWorking = false
        }
    }

    private func remove(_ cleanup: AppModel.Cleanup) {
        isWorking = true
        Task {
            removed = await model.removeLeftovers(cleanup)
            isWorking = false
        }
    }

    private func explain(_ cleanup: AppModel.Cleanup) -> String {
        var parts: [String] = []
        if !cleanup.projects.isEmpty {
            parts.append("These files go. If you make one of these games again, all of its code is compiled again, which takes longer.")
            parts.append(Self.lines(cleanup.projects.map { "\($0.name): \($0.bytes.formatted(.byteCount(style: .file)))\($0.isPackageGone ? " (its .pkg is no longer in the project)" : "")" }))
        }
        if !cleanup.kept.isEmpty { parts.append("These stay as they are:\n" + Self.lines(cleanup.kept.map { "\($0.name): \($0.reason)" })) }
        return parts.joined(separator: "\n\n")
    }

    private static func lines(_ all: [String]) -> String { (all.prefix(12) + (all.count > 12 ? ["and \(all.count - 12) more"] : [])).joined(separator: "\n") }
}
