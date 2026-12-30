import XRecomp360Core
import SwiftUI

/// Offers to set up the PS5 build tools, and says before that what comes from where.
struct PS5SetupView: View {
    let setup: PS5SetupModel
    /// Only the tool for small updates is missing.
    var isForUpdates = false
    @Environment(AppModel.self) private var model

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                if isForUpdates {
                    Text("One More Tool").font(.headline).accessibilityIdentifier("ps5.setup.title")
                    Text("Small updates need a tool that this Mac does not have yet. It is downloaded and built once, which takes a few minutes. You can make a .pkg without it.").fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(setup.hasStarted && !setup.isRunning ? "Finish the Setup" : "Set Up Once").font(.headline).accessibilityIdentifier("ps5.setup.title")
                    Text("To build for the PS5, the app needs a small Linux system, a compiler and a few open tools. It downloads and builds all of it by itself. You need no Xcode, no Terminal and no password.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("It needs \(PS5Installer.spaceNeeded.formatted(.byteCount(style: .file))) of free space and an internet connection, and uses the Mac fully while it builds. That took 25 minutes on an M2 Pro. You can cancel at any time and go on later. macOS may ask to install Rosetta, which the compiler needs.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if setup.hasStarted, !setup.isRunning {
                        Text("If an older version of the app set up the tools, only the new parts are added. That is much shorter.").fixedSize(horizontal: false, vertical: true)
                    }
                }
                DisclosureGroup("What it downloads") { parts.padding(.top, 6) }
                if setup.isRunning { progress } else {
                    if let error = setup.error {
                        WarningPanel(error: error).accessibilityIdentifier("ps5.setup.error")
                        if FileManager.default.fileExists(atPath: setup.logFile.path) { Button("Show Log File") { model.showInFinder(setup.logFile) } }
                    }
                    Button(setup.hasStarted ? "Continue Setup" : "Set Up") { setup.start() }
                        .buttonStyle(.borderedProminent).disabled(model.recompiler.isBusy || setup.backend == nil).accessibilityIdentifier("ps5.setup.start")
                    if setup.backend == nil { Text("This copy of the app was built without the PS5 runtime, so it cannot do this.").foregroundStyle(.orange) }
                }
            }
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var parts: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(PS5SetupCatalog.parts) { part in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(part.title)
                        Link(part.page.host()! + part.page.path(), destination: part.page).font(.callout)
                    }
                    Text("\(part.use). Licence: \(part.licence)").font(.callout).foregroundStyle(.secondary)
                }
            }
            Text("Each part comes from its own publisher and is checked before it is used. None of them is made by XRecomp360 or by Sony. They go into \(setup.folder.path), and the button Remove on the PS5 Builder page deletes them.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var progress: some View {
        Divider()
        let steps = PS5SetupStep.allCases, now = steps.firstIndex { $0 == setup.step } ?? 0
        ForEach(Array(steps.enumerated()), id: \.element) { index, step in
            HStack {
                Image(systemName: index < now ? "checkmark.circle.fill" : index == now ? "circle.dotted" : "circle").foregroundStyle(index < now ? .green : .secondary)
                Text(step.title).foregroundStyle(index <= now ? .primary : .secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(step.title): \(index < now ? "Done" : index == now ? "Running" : "Not started")")
        }
        HStack(spacing: 10) {
            if let bytes = setup.download?.bytes, let total = bytes.total, total > 0 {
                ProgressView(value: Double(min(bytes.done, total)), total: Double(total)).frame(width: 120)
            } else if let step = setup.activity?.step, let total = setup.activity?.totalSteps, total > 0 {
                ProgressView(value: Double(min(step, total)), total: Double(total)).frame(width: 120)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(detail).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            Spacer()
            if let start = setup.startedAt { ElapsedTime(start: start) }
            Button("Cancel") { setup.cancel() }.disabled(setup.isCancelling).accessibilityIdentifier("ps5.setup.cancel")
        }
    }

    private var detail: String {
        if setup.isCancelling { return "Stopping" }
        if let download = setup.download {
            return "Downloading \(download.name), \(download.bytes.done.formatted(.byteCount(style: .file)))" + (download.bytes.total.map { " of \($0.formatted(.byteCount(style: .file)))" } ?? "")
        }
        if let activity = setup.activity, let step = activity.step, let total = activity.totalSteps { return "\(activity.operation), \(step) of \(total)" }
        return setup.lastLine ?? "Working"
    }
}
