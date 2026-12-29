import XRecomp360Core
import SwiftUI

struct RecompilerView: View {
    private enum Pane: String, CaseIterable, Identifiable {
        case output, problems, history
        var id: String { rawValue }
    }

    private enum Question: Identifiable {
        case replaceFiles, force, allowImport
        var id: Self { self }
    }

    @Environment(AppModel.self) private var model
    /// Closed until someone opens it, because making a .pkg does not need these tools.
    @State private var showsMacTools: Bool?
    @State private var pane = Pane.output
    @State private var question: Question?

    private var recompiler: RecompilerModel { model.recompiler }

    var body: some View {
        if let project = recompiler.project {
            VSplitView {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        setup(project)
                        steps(project)
                    }
                    .padding(20)
                    .frame(maxWidth: 1_000, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .frame(minHeight: 200, idealHeight: 380)
                results(project)
                    .frame(minHeight: 180, idealHeight: 260)
            }
            .task { await recompiler.refreshTools() }
            .onChange(of: recompiler.startedAt) { if recompiler.isBusy { pane = .output } else if !recompiler.problems.isEmpty { pane = .problems } }
            .confirmationDialog(title, isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), presenting: question) { question in
                switch question {
                case .replaceFiles: Button("Replace Files", role: .destructive) { recompiler.createProject(replacing: true) }
                case .force: Button("Write Code Despite Errors") { recompiler.generate(force: true) }
                case .allowImport: Button("Allow Writing") { recompiler.allowImportWrites() }
                }
            } message: { question in
                switch question {
                case .replaceFiles: Text("ReXGlue writes the manifest, CMakeLists.txt and CMakePresets.json in \(project.rexFolder.path) again. Your changes in those files are lost. Files in src stay as they are.")
                case .force: Text("ReXGlue writes code although it found errors. The program will stop or misbehave where a function is missing. The run and its builds are marked, and are never shown as a plain success.")
                case .allowImport: Text("ReXGlue will write generated code, a new SDK version in the manifest, and builds into \(project.rexFolder.path).")
                }
            }
        } else {
            ContentUnavailableView {
                Label("No Game Chosen", systemImage: "cpu")
            } description: {
                Text(model.projects.chooseHint)
            } actions: {
                Button("New Project…") { model.newProject() }.buttonStyle(.borderedProminent)
                Button("Show Projects") { model.section = .projects }
            }
        }
    }

    private var title: String {
        switch question {
        case .replaceFiles: "Create the project files again?"
        case .force: "Write code despite errors?"
        case .allowImport: "Let ReXGlue write to the imported project?"
        case nil: ""
        }
    }

    // MARK: Tools and SDK

    private func setup(_ project: Project) -> some View {
        GroupBox("Tools") {
            VStack(alignment: .leading, spacing: 10) {
                sdk(project)
                Divider()
                DisclosureGroup(isExpanded: Binding(get: { showsMacTools ?? !helperIsReady }, set: { showsMacTools = $0 })) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(helperIsReady ? "The tools below are only for step 3, a program for this Mac. A .pkg for the PS5 does not need them."
                            : "The tools below are for step 3, a program for this Mac. CMake and Ninja are also needed to read a game with this ReXGlue version.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("recompiler.toolsNote")
                        HStack(alignment: .top, spacing: 16) {
                            let reports = recompiler.tools.filter { !$0.tool.isOnlyForSourceBuild }
                            if reports.isEmpty { Text("Looking for the tools").foregroundStyle(.secondary) }
                            if recompiler.toolProblems.isEmpty {
                                ForEach(reports) { ToolRow(report: $0) }
                            } else {
                                VStack(alignment: .leading, spacing: 8) { ForEach(reports) { ToolRow(report: $0) } }
                            }
                            Spacer()
                            if recompiler.toolProblems.contains(where: { $0.tool == .cmake || $0.tool == .ninja }) {
                                Button("Download CMake and Ninja") { recompiler.downloadMacTools() }.disabled(recompiler.isBusy).accessibilityIdentifier("recompiler.downloadTools")
                                    .help("\(MacBuildTools.bytes.formatted(.byteCount(style: .file))) from their GitHub pages, into the app's own folder")
                            }
                            Button("Check Again") { Task { await recompiler.refreshTools() } }.disabled(recompiler.isCheckingTools || recompiler.isBusy)
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text(helperIsReady ? "Tools for a Mac program, not needed for a .pkg" : "Tools for a Mac program and for reading a game")
                }
                .accessibilityIdentifier("recompiler.macTools")
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The app brings the helper that reads executables for its own ReXGlue version. For any other it is built with CMake and Ninja.
    private var helperIsReady: Bool {
        guard let sdk = recompiler.sdk else { return true }
        return sdk.version == SDKCatalog.current.version && sdk.commit == SDKCatalog.current.commit
    }

    @ViewBuilder private func sdk(_ project: Project) -> some View {
        switch recompiler.resolution {
        case .ready(let sdk):
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    StatusBadge(text: sdk.label, tone: .good).accessibilityIdentifier("recompiler.sdk")
                    Text("\(sdk.kind.title), \(sdk.folder.path)").font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    if !ReXGlueOutputParser.knows(version: sdk.version) {
                        Text("XRecomp360 was not tested with this version. It shows the output, but cannot list the problems.").font(.callout).foregroundStyle(.orange)
                    }
                }
                Spacer()
                if recompiler.sdks.count > 1 {
                    Menu("Use Another") {
                        ForEach(recompiler.sdks.filter { $0.id != sdk.id }) { other in Button("\(other.label), \(other.kind.title)") { recompiler.use(other) } }
                    }
                    .fixedSize()
                }
                Button("Set Up…") { recompiler.openSetup() }
            }
            .disabled(recompiler.isBusy)
        case .noneInstalled:
            WarningPanel(message: "The ReXGlue SDK is not set up.") {
                Button("Set Up…") { recompiler.openSetup() }.accessibilityIdentifier("recompiler.setup").disabled(recompiler.isBusy)
            }
        case .pinnedMissing(let version, let commit, let available):
            WarningPanel(message: "This project uses ReXGlue \(version)\(commit.map { " (\($0.prefix(8)))" } ?? ""), which is not set up here.\(available == nil ? "" : " Another version can give different code.")") {
                if let available { Button("Use \(available.label)") { recompiler.use(available) } }
                Button("Set Up…") { recompiler.openSetup() }
            }
            .disabled(recompiler.isBusy)
        }
    }

    // MARK: Steps

    private func steps(_ project: Project) -> some View {
        GroupBox("Steps") {
            VStack(alignment: .leading, spacing: 14) {
                if !recompiler.hasGame {
                    WarningPanel(message: "No game executable is chosen.") {
                        Button("Choose Game…") { model.chooseGameSource() }
                    }
                }
                if recompiler.needsImportPermission {
                    WarningPanel(message: "This imported project is read only.") { Button("Allow Writing…") { question = .allowImport } }
                }
                step("1. Project files", recompiler.manifest?.path ?? "Not created yet", done: recompiler.manifest != nil) {
                    if project.origin == .created {
                        if recompiler.manifest == nil {
                            Button("Create") { recompiler.createProject() }.accessibilityIdentifier("recompiler.create").disabled(!canRun)
                        } else {
                            Button("Create Again…") { question = .replaceFiles }.disabled(!canRun)
                        }
                    }
                    if recompiler.manifest != nil { Button("Show in Finder") { model.showInFinder(project.rexFolder) } }
                }
                step("2. Generated code", recompiler.hasGeneratedCode || recompiler.history.first { $0.kind == .codegen }?.outcome != .succeeded ? describe(.codegen, "Not generated yet") : "Removed. Make .pkg or Generate makes it again", done: recompiler.hasGeneratedCode) {
                    let ready = canRun && recompiler.manifest != nil && !recompiler.needsImportPermission
                    Button("Generate") { recompiler.generate() }.accessibilityIdentifier("recompiler.generate").disabled(!ready)
                    more("More ways to generate code") {
                        Button("Generate Even If Up to Date") { recompiler.generate(ignoringStamp: true) }
                        Button("Write Code Despite Errors…") { question = .force }
                    }
                    .disabled(!ready)
                }
                step("3. Build", describe(.build, "Not built yet"), done: recompiler.program != nil) {
                    Picker("Configuration", selection: Binding(get: { project.buildConfiguration }, set: recompiler.setConfiguration)) {
                        ForEach(BuildConfiguration.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(recompiler.isBusy)
                    Picker("Jobs", selection: Binding(get: { project.buildJobs }, set: recompiler.setJobs)) {
                        Text("Automatic jobs").tag(Int?.none)
                        ForEach(1...max(ProcessInfo.processInfo.processorCount, project.buildJobs ?? 1), id: \.self) { Text("\($0) at once").tag(Int?.some($0)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help("How many compilers run at once. Fewer use less memory.")
                    .disabled(recompiler.isBusy)
                    let ready = canRun && recompiler.hasGeneratedCode && !recompiler.needsImportPermission && recompiler.toolProblems.isEmpty
                    Button("Build") { recompiler.build() }.accessibilityIdentifier("recompiler.build").disabled(!ready)
                    more("More ways to build") { Button("Clean and Build") { recompiler.build(clean: true) } }.disabled(!ready)
                    if let program = recompiler.program { Button("Show in Finder") { model.showInFinder(program) } }
                }
                Text("Step 3 is optional and makes a Mac program. That it compiles does not mean that the game works.").font(.callout).foregroundStyle(.secondary)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func more<Items: View>(_ label: String, @ViewBuilder items: () -> Items) -> some View {
        Menu { items() } label: { Label(label, systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
            .menuIndicator(.hidden)
            .fixedSize()
            .help(label)
    }

    private var canRun: Bool { !recompiler.isBusy && recompiler.sdk != nil && recompiler.hasGame }

    private func describe(_ kind: RunKind, _ missing: String) -> String {
        guard let run = recompiler.history.first(where: { $0.kind == kind }) else { return missing }
        return "\(run.outcomeTitle), \(run.startedAt.formatted(date: .abbreviated, time: .shortened))"
    }

    private func step<Buttons: View>(_ title: String, _ text: String, done: Bool, @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? .green : .secondary).accessibilityLabel(done ? "Present" : "Not present")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer()
            buttons()
        }
    }

    // MARK: Results

    private func results(_ project: Project) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Show", selection: $pane) {
                    Text("Output").tag(Pane.output)
                    Text("Problems (\(recompiler.problems.count))").tag(Pane.problems)
                    Text("History").tag(Pane.history)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if recompiler.isBusy {
                    ActivityLine(recompiler: recompiler)
                } else if let run = recompiler.shown {
                    StatusBadge(text: "\(run.kind.title): \(run.outcomeTitle)", tone: run.tone).accessibilityIdentifier("recompiler.result")
                    if let code = run.exitCode { Text("Exit code \(code)").foregroundStyle(.secondary) }
                    if let duration = run.durationText { Text(duration).foregroundStyle(.secondary) }
                    Spacer()
                    if let log = run.logFile { Button("Show Log File") { model.showInFinder(log) } }
                } else {
                    Spacer()
                }
            }
            .lineLimit(1)
            .padding(10)
            Divider()
            switch pane {
            case .output: output
            case .problems: problemList
            case .history: historyList
            }
        }
    }

    @ViewBuilder private var output: some View {
        if recompiler.console.isEmpty, !recompiler.isBusy {
            ContentUnavailableView("No Output", systemImage: "terminal", description: Text("The output of the tools appears here as they run."))
        } else {
            ConsoleView(recompiler: recompiler)
        }
    }

    @ViewBuilder private var problemList: some View {
        if recompiler.problems.isEmpty {
            ContentUnavailableView("No Problems Found in the Output", systemImage: "checkmark.circle", description: Text("The output has the full text of the run."))
        } else {
            List(Array(recompiler.problems.enumerated()), id: \.offset) { _, problem in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        StatusBadge(text: problem.message, tone: problem.severity == .error ? .error : .warning)
                        if let location = problem.location { Text(location).font(.callout.monospaced()).foregroundStyle(.secondary) }
                    }
                    if problem.category == "UnresolvedCall", model.analyzer.managesFiles, let address = problem.address.flatMap(UInt32.init(hexAddress:)) {
                        Spacer()
                        Button("Add as Function…") {
                            model.analyzer.sheet = .hint(FunctionHint(address: address, reason: "Codegen reports an unresolved call to it" + (problem.callSite.map { " from \($0)" } ?? "")))
                        }
                        .help("Tells ReXGlue that a function starts at this address. Generate the code again afterwards.")
                        .disabled(recompiler.isBusy)
                    }
                }
                .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private var historyList: some View {
        if recompiler.history.isEmpty {
            ContentUnavailableView("No Runs Yet", systemImage: "clock")
        } else {
            List(recompiler.history) { run in
                Button {
                    recompiler.select(run)
                    pane = .output
                } label: {
                    RunRow(run: run).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(recompiler.isBusy)
            }
        }
    }
}

private struct ToolRow: View {
    let report: ToolReport

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            StatusBadge(text: "\(report.tool.title) \(report.version?.description ?? "")", tone: tone)
            if let location = report.location { Text(location.path).font(.callout).foregroundStyle(.secondary) }
            if let problem { Text(problem).font(.callout).textSelection(.enabled) }
        }
    }

    /// Only the Mac program needs these tools, so a missing one is not a fault.
    private var tone: StatusBadge.Tone {
        switch report.state {
        case .ready: .good
        case .missing: .neutral
        case .tooOld, .broken: .warning
        }
    }

    private var installHint: String {
        switch report.tool {
        case .cmake, .ninja: "Use the download button, or Homebrew: \(report.tool.installCommand ?? "")"
        default: report.tool.installHint
        }
    }

    private var problem: String? {
        switch report.state {
        case .ready: nil
        case .missing: "Not installed. \(installHint)"
        case .tooOld(let minimum): "ReXGlue needs version \(minimum) or newer. \(installHint)"
        case .broken(let reason): "\(reason) \(installHint)"
        }
    }
}
