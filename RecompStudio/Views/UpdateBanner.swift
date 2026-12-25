import SwiftUI

/// Says at the top of the window that there is a new version, and shows how far its installation is.
struct UpdateBanner: View {
    let updates: UpdateModel
    @State private var showsNotes = false

    var body: some View {
        if updates.state != .idle {
            HStack(spacing: 12) {
                content
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("update.banner")
        }
    }

    @ViewBuilder private var content: some View {
        switch updates.state {
        case .idle: EmptyView()
        case .checking: working("Looking for updates…")
        case .available:
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint).font(.title2)
            Text("XRecomp360 \(updates.version) is available").fontWeight(.medium).accessibilityIdentifier("update.title")
            if !updates.notes.isEmpty {
                Button("What’s New") { showsNotes = true }.buttonStyle(.link).accessibilityIdentifier("update.notes")
                    .popover(isPresented: $showsNotes, arrowEdge: .bottom) { notes }
            }
            Spacer()
            Button("Later") { updates.close() }.accessibilityIdentifier("update.later")
            if let page = updates.page {
                Link("Open Download Page", destination: page)
            } else {
                Button("Update and Restart") { updates.install() }.buttonStyle(.borderedProminent).accessibilityIdentifier("update.install")
            }
        case .downloading(let part):
            if let part { ProgressView(value: part).frame(width: 160) } else { ProgressView().controlSize(.small) }
            Text("Downloading XRecomp360 \(updates.version)…")
            Spacer()
            Button("Cancel") { updates.close() }.accessibilityIdentifier("update.cancel")
        case .unpacking: working("Checking and unpacking the update…")
        case .waiting: working("The update is ready. XRecomp360 restarts when its current work is done and no game is waiting.")
        case .installing: working("Restarting…")
        case .upToDate:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text("XRecomp360 is up to date.").accessibilityIdentifier("update.current")
            Spacer()
            Button("Close") { updates.close() }
        case .failed(let message):
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).accessibilityIdentifier("update.error")
            Spacer()
            Button("Close") { updates.close() }
        }
    }

    @ViewBuilder private func working(_ text: String) -> some View {
        ProgressView().controlSize(.small)
        Text(text).accessibilityIdentifier("update.progress")
        Spacer()
    }

    private var notes: some View {
        ScrollView {
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            Text((try? AttributedString(markdown: updates.notes, options: options)) ?? AttributedString(updates.notes))
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
        .frame(width: 380).frame(maxHeight: 320)
    }
}

/// The part of the Settings page about updates.
struct UpdateSettings: View {
    @Bindable var updates: UpdateModel

    var body: some View {
        Section {
            LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown")
            if updates.isOn {
                Toggle("Look for updates when the app opens", isOn: $updates.checksAutomatically).accessibilityIdentifier("settings.updates.automatic")
                LabeledContent(status) {
                    Button("Check for Updates") { updates.check() }.disabled(!updates.canCheck).accessibilityIdentifier("settings.updates.check")
                }
            }
        } header: {
            Text("Updates")
        } footer: {
            Text(updates.isOn ? "Nothing is installed before you choose Update and Restart. While the app is open, it looks once a day." : "This copy of the app cannot update itself.").foregroundStyle(.secondary)
        }
    }

    private var status: String {
        switch updates.state {
        case .checking: "Looking for updates…"
        case .available: "XRecomp360 \(updates.version) is available"
        case .downloading, .unpacking, .waiting, .installing: "Updating to \(updates.version)"
        case .upToDate: "XRecomp360 is up to date"
        case .failed(let message): message
        case .idle: updates.lastCheck.map { "Last checked \($0.formatted(.relative(presentation: .named)))" } ?? "Not checked yet"
        }
    }
}
