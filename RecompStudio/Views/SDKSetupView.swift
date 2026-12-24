import RecompStudioCore
import SwiftUI

/// Says what will be downloaded or built, from where and to where, before anything happens.
struct SDKSetupView: View {
    let recompiler: RecompilerModel
    @Environment(\.dismiss) private var dismiss

    private let release = SDKCatalog.current

    var body: some View {
        VStack(spacing: 0) {
            if recompiler.isBusy {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Setting up ReXGlue \(release.version)").font(.title3.weight(.semibold))
                    ActivityLine(recompiler: recompiler)
                    ConsoleView(recompiler: recompiler).border(.separator)
                }
                .padding(20)
            } else {
                Form {
                    if HostArchitecture.current == .appleSilicon { package }
                    if !recompiler.foundSDKs.isEmpty { found }
                    folder
                    source
                }
                .formStyle(.grouped)
            }
            Divider()
            if let error = recompiler.setupError {
                WarningPanel(error: error).padding([.horizontal, .top], 16)
                if let details = error.details {
                    ScrollView { Text(details).font(.callout.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 90)
                        .padding(.horizontal, 16)
                }
            }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).disabled(recompiler.isBusy)
            }
            .padding(16)
        }
        .frame(width: 660, height: 560)
        .interactiveDismissDisabled(recompiler.isBusy)
    }

    private var package: some View {
        Section {
            LabeledContent("Version", value: "\(release.version), commit \(release.commit.prefix(8))")
            LabeledContent("From") { Text(release.packageURL.absoluteString).textSelection(.enabled) }
            LabeledContent("Size", value: release.packageBytes.formatted(.byteCount(style: .file)))
            LabeledContent("SHA-256") { Text(release.packageSHA256).font(.callout.monospaced()).textSelection(.enabled) }
            Button("Download and Install") { recompiler.downloadSDK() }.accessibilityIdentifier("sdk.download")
        } header: {
            Text("Prebuilt package (recommended)")
        } footer: {
            Text("XRecomp360 checks the SHA-256 before it unpacks the file into its own Application Support folder.").foregroundStyle(.secondary)
        }
    }

    private var found: some View {
        Section("Already on this Mac") {
            ForEach(recompiler.foundSDKs, id: \.self) { url in
                HStack {
                    Text(url.path).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Spacer()
                    Button("Use This SDK") { recompiler.addSDK(url) }
                }
            }
        }
    }

    private var folder: some View {
        Section("A folder you already have") {
            HStack {
                Text("An unpacked package, or a source folder that was built.").foregroundStyle(.secondary)
                Spacer()
                Button("Choose Folder…") { recompiler.chooseSDK() }.accessibilityIdentifier("sdk.choose")
            }
        }
    }

    private var source: some View {
        let missing = recompiler.tools.filter { !$0.isReady }
        return Section {
            LabeledContent("From") { Text("\(release.sourceURL.absoluteString), tag \(release.sourceTag)").textSelection(.enabled) }
            ForEach(missing) { report in
                WarningPanel(message: "\(report.tool.title) is not ready. \(report.tool.installHint)")
            }
            Button("Download and Build") { recompiler.buildSDK() }
                .disabled(recompiler.isCheckingTools || recompiler.tools.isEmpty || !missing.isEmpty)
        } header: {
            Text("Build from source")
        } footer: {
            Text("This runs Git, CMake and the compilers, needs the Vulkan SDK, and uses several gigabytes. ReXGlue's own install step also writes a small entry to ~/.cmake/packages/rexglue, so that CMake can find it.").foregroundStyle(.secondary)
        }
    }
}
