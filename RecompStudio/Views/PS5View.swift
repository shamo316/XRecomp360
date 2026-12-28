import RecompStudioCore
import SwiftUI

/// Makes the PS5 version of the active project one step at a time, and shows the build tools and what was tested on a console.
struct PS5View: View {
    @Environment(AppModel.self) private var model
    @State private var open: String?
    @State private var asksToRemove = false

    private var setup: PS5SetupModel { model.ps5.setup }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PS5StepsView()
                if let problem = model.ps5.problem {
                    WarningPanel(error: problem)
                }
                if let overview = model.ps5.overview {
                    summary(overview)
                    toolchain
                    areas(overview)
                    elsewhere(overview)
                }
                backend
            }
            .padding(24)
            .frame(maxWidth: 1_000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .confirmationDialog("Remove the PS5 build tools?", isPresented: $asksToRemove) {
            Button("Remove", role: .destructive) { setup.remove() }
        } message: {
            Text("This deletes the tools in \(setup.folder.path) and frees \(setup.size?.formatted(.byteCount(style: .file)) ?? "several gigabytes"). Your projects and packages stay. The next package needs the setup again.")
        }
        .onAppear {
            setup.refresh()
            model.ps5.reload()
            model.ps5.checkTools()
        }
    }

    private func summary(_ overview: PS5Overview) -> some View {
        let tested = overview.count(.testedOnHardware), partly = overview.count(.partlyTested), missing = overview.count(.missing), total = overview.areas.count
        let untested = total - tested - partly - missing
        let rest = [(partly, "partly tested"), (untested, "not tested"), (missing, "missing")].filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? "is" : "are") \($0.1)" }
        return VStack(alignment: .leading, spacing: 6) {
            Text(missing == total ? "No PS5 runtime is chosen" : "PS5 Runtime").font(.title2.weight(.semibold)).accessibilityIdentifier("ps5.title")
            Text("\(tested) of \(total) areas are tested on a console\(rest.isEmpty ? "" : rest.count == 1 ? ", and \(rest[0])" : ", \(rest.dropLast().joined(separator: ", ")), and \(rest[rest.count - 1])").").accessibilityIdentifier("ps5.counts")
            Text("The runtime is experimental. That these areas work does not say that every game does. The areas are for ReXGlue \(overview.sdkVersion).")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var toolchain: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Build Tools").font(.headline)
            Text(model.ps5.toolchain?.path ?? "They are not set up yet. The Make .pkg page does it, or choose a folder that has them.")
                .foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if model.ps5.isCheckingTools {
                HStack { ProgressView().controlSize(.small); Text("Looking at the tools…") }
            }
            ForEach(model.ps5.tools) { tool in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(tool.part.title)
                        Spacer(minLength: 12)
                        StatusBadge(text: tool.state.title, tone: tool.state.tone).font(.callout)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("ps5.tool.\(tool.id)")
                    Text(tool.detail).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if let command = tool.command {
                        Text("Run in Terminal: \(command)").font(.callout.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack {
                Button("Choose Folder…") { model.ps5.chooseToolchain() }.accessibilityIdentifier("ps5.chooseTools")
                if model.ps5.toolchain != nil { Button("Check Again") { model.ps5.checkTools() }.disabled(model.ps5.isCheckingTools) }
                if model.ps5.hasChosenToolchain { Button("Do Not Use") { model.ps5.setToolchain(nil) } }
                if setup.hasStarted {
                    Button("Remove…") { asksToRemove = true }.disabled(setup.isRunning || model.recompiler.isBusy).accessibilityIdentifier("ps5.setup.remove")
                }
            }
        }
    }

    private func areas(_ overview: PS5Overview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Areas").font(.headline)
            ForEach(overview.areas) { area in
                DisclosureGroup(isExpanded: Binding(get: { open == area.id }, set: { open = $0 ? area.id : nil })) {
                    details(area)
                } label: {
                    HStack {
                        Text(area.title)
                        Spacer(minLength: 12)
                        StatusBadge(text: area.status.title, tone: area.status.tone).font(.callout)
                    }
                    .contentShape(.rect)
                    .onTapGesture { open = open == area.id ? nil : area.id }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("ps5.area.\(area.id)")
                }
            }
        }
    }

    private func details(_ area: PS5Area) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 6) {
            row("On the PS5", area.work)
            row("In ReXGlue", area.interface)
            row("Change to ReXGlue", area.sdkChange)
            if let note = area.note { row("Note", note) }
            ForEach(Array(area.tests.enumerated()), id: \.offset) { _, test in
                row("Console test", "\(test.passed ? "Passed" : "Failed") on \(test.date), \(test.console), system \(test.systemVersion), build \(test.build). \(test.result)")
            }
        }
        .textSelection(.enabled)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func elsewhere(_ overview: PS5Overview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tested on Other Systems").font(.headline)
            Text("This helps to plan the work. It does not count as PS5 progress.").foregroundStyle(.secondary)
            ForEach(overview.elsewhere, id: \.title) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                    Text("Tested on \(item.platform) only, \(item.date)").font(.callout).foregroundStyle(.secondary)
                    Text(item.result).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var backend: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PS5 Backend").font(.headline)
            Text(model.ps5.backend?.path ?? "None. Choose the folder recompstudio-ps5-runtime. The steps above run its scripts, and this page reads the status of each area from the file \(PS5Overview.fileName) in it.")
                .foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Choose Folder…") { model.ps5.chooseBackend() }.accessibilityIdentifier("ps5.choose")
                if model.ps5.backend != nil { Button("Read Again") { model.ps5.reload() } }
                if model.ps5.hasChosenBackend { Button("Do Not Use") { model.ps5.setBackend(nil) } }
            }
        }
    }
}

extension PS5ToolReport.State {
    var title: String {
        switch self {
        case .present: "Present"
        case .missing: "Missing"
        case .unknown: "Not checked"
        case .unusable: "Cannot be used"
        }
    }

    var tone: StatusBadge.Tone {
        switch self {
        case .present: .good
        case .missing, .unusable: .warning
        case .unknown: .neutral
        }
    }
}

extension PS5AreaStatus {
    var tone: StatusBadge.Tone {
        switch self {
        case .missing, .written: .neutral
        case .compiles, .partlyTested: .warning
        case .testedOnHardware: .good
        }
    }
}
