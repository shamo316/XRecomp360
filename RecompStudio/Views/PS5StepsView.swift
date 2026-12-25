import RecompStudioCore
import SwiftUI

/// One button from a game to a `.pkg`, with what the app did on the way.
struct AutomaticPackageView: View {
    @Environment(AppModel.self) private var model

    private var recompiler: RecompilerModel { model.recompiler }
    private var state: RecompilerModel.Automatic? { recompiler.automatic.flatMap { $0.projectID == recompiler.project?.id ? $0 : nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Make a .pkg").font(.title2.weight(.semibold))
            Text("The package holds your game. It is for your own console, already opened for homebrew, and not for sharing. Sony has not signed it.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if recompiler.needsPS5Setup || model.ps5.setup.isRunning { PS5SetupView(setup: model.ps5.setup) }
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Button("Choose Game and Make .pkg…") { model.makePackageFromGame() }
                            .buttonStyle(.borderedProminent).accessibilityIdentifier("ps5.auto.choose")
                        if let project = recompiler.project, recompiler.hasGame, project.origin == .created {
                            Button("Make .pkg from “\(project.displayName)”") { recompiler.makePackage() }.lineLimit(1).truncationMode(.middle).accessibilityIdentifier("ps5.auto.active")
                        }
                    }
                    .disabled(recompiler.isBusy || recompiler.needsPS5Setup || model.ps5.setup.isRunning)
                    Text("Does every step by itself, adds known fixes for the exact game, and repairs code that ReXGlue got wrong where it can. It stops and says why when it cannot. If ReXGlue is not set up, it is downloaded (36 MB).")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let state { progress(state) }
                    if recompiler.ps5State.package != nil, recompiler.ps5 != nil {
                        HStack {
                            Button("Repair from game.log…") { model.chooseGameLog() }.disabled(recompiler.isBusy).accessibilityIdentifier("ps5.auto.log")
                            Text("If the game stopped on the PS5, its log can name a function that ReXGlue had missed.").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private func progress(_ state: RecompilerModel.Automatic) -> some View {
        Divider()
        ForEach(AutomaticStep.allCases) { step in
            let done = state.package != nil || step.rawValue < state.step.rawValue, current = step == state.step && !done
            HStack {
                Image(systemName: done ? "checkmark.circle.fill" : current ? (state.error != nil ? "xmark.circle.fill" : "circle.dotted") : "circle")
                    .foregroundStyle(done ? .green : current && state.error != nil ? .red : .secondary)
                Text(step.title).foregroundStyle(done || current ? .primary : .secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(step.title): \(done ? "Done" : current ? (state.error != nil ? "Failed" : state.isRunning ? "Running" : "Stopped") : "Not started")")
        }
        if state.isRunning { ActivityLine(recompiler: recompiler) }
        ForEach(Array(state.notes.enumerated()), id: \.offset) { _, note in
            Label(note.text, systemImage: note.kind == .fixed ? "wrench.and.screwdriver" : "exclamationmark.triangle")
                .foregroundStyle(note.kind == .fixed ? Color.primary : .orange)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        if let error = state.error {
            WarningPanel(error: error).accessibilityIdentifier("ps5.auto.error")
            if let log = recompiler.shown?.logFile { Button("Show Log File") { model.showInFinder(log) } }
        }
        if state.wasCancelled { Text("Cancelled. The next run goes on with what is there.").foregroundStyle(.secondary) }
        if let package = state.package {
            HStack {
                StatusBadge(text: "The .pkg is ready", tone: .good).accessibilityIdentifier("ps5.auto.ready")
                Button("Show in Finder") { model.showInFinder(package) }
            }
            if let size = try? package.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                Text("\(package.lastPathComponent), \(Int64(size).formatted(.byteCount(style: .file))). Estimated free space needed on the PS5: \(PS5Output.spaceToInstall(Int64(size)).formatted(.byteCount(style: .file))).")
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            Text("It was checked on this Mac only. The app cannot tell whether the game starts, looks right or runs at the right speed. Play it on the PS5 to find out.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The three steps from the active project to a `.pkg`. Their runs share the output and history of the Recompiler page.
struct PS5StepsView: View {
    @Environment(AppModel.self) private var model
    @State private var title = ""
    @State private var appID = ""

    private var recompiler: RecompilerModel { model.recompiler }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Step by Step").font(.headline)
            if let project = recompiler.project, let output = recompiler.ps5 {
                GroupBox { steps(project, output).padding(8).frame(maxWidth: .infinity, alignment: .leading) }
            } else {
                HStack {
                    Text("Create a project, or make one active in Projects.")
                    Button("Show Projects") { model.section = .projects }
                }
            }
        }
        .task(id: recompiler.ps5) { fill() }
        .task { await recompiler.refresh() }
    }

    private func fill() {
        title = recompiler.ps5?.title ?? ""
        appID = recompiler.ps5?.appID ?? ""
    }

    @ViewBuilder private func steps(_ project: Project, _ output: PS5Output) -> some View {
        let state = recompiler.ps5State
        VStack(alignment: .leading, spacing: 14) {
            ForEach(problems(project), id: \.text) { problem in
                WarningPanel(message: problem.text) { if let section = problem.section { Button("Show \(section.title)") { model.section = section } } }
            }
            HStack(alignment: .firstTextBaseline) {
                TextField("Name on the PS5", text: $title).accessibilityIdentifier("ps5.name")
                TextField("App id", text: $appID).frame(width: 110).monospaced().accessibilityIdentifier("ps5.appID")
                    .help("PPSA and five digits. Each game on your console needs its own. Another id starts with empty folders and without the old saves.")
                Button("Save") { recompiler.setPS5(title: title, appID: appID) }.disabled(title == output.title && appID == output.appID)
                Divider().frame(height: 16)
                Button(state.hasIcon ? "Change Icon…" : "Choose Icon…") { recompiler.choosePS5Icon() }
                if state.hasIcon { Button("Use the Game's Picture") { recompiler.removePS5Icon() } }
            }
            .textFieldStyle(.roundedBorder)
            .disabled(recompiler.isBusy)
            step("1. Game files", state.hasGame ? output.game.path : "Copies the files out of your disc image, package or folder, which stays as it is", .ps5Files, done: state.hasGame) {
                Button(state.hasGame ? "Unpack Again" : "Unpack") { recompiler.unpackForPS5() }.accessibilityIdentifier("ps5.unpack").disabled(!canRun)
            }
            step("2. PS5 program", "Compiles the generated code for the PS5. The first build of a game can take long", .ps5Build, done: state.hasProgram) {
                Button("Build") { recompiler.buildForPS5() }.accessibilityIdentifier("ps5.build").disabled(!canRun || recompiler.ps5Kit == nil || !recompiler.hasGeneratedCode)
            }
            step("3. Package", state.package?.lastPathComponent ?? "Packs the game and checks the result", .ps5Package, done: state.package != nil) {
                Button("Make .pkg") { recompiler.packageForPS5() }.accessibilityIdentifier("ps5.package").disabled(!canRun || recompiler.ps5Kit == nil || !state.hasGame || !state.hasProgram)
                if let package = state.package { Button("Show in Finder") { model.showInFinder(package) } }
            }
            if recompiler.isBusy, recompiler.automatic?.isRunning != true {
                ActivityLine(recompiler: recompiler)
            } else if let run = recompiler.shown, run.kind.isPS5 {
                HStack {
                    StatusBadge(text: "\(run.kind.title): \(run.outcomeTitle)", tone: run.tone).accessibilityIdentifier("ps5.result")
                    if let duration = run.durationText { Text(duration).foregroundStyle(.secondary) }
                    Spacer()
                    if let log = run.logFile { Button("Show Log File") { model.showInFinder(log) } }
                }
                if let summary = run.summary { Text(summary).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
                ForEach(Array(recompiler.problems.prefix(5).enumerated()), id: \.offset) { _, problem in
                    StatusBadge(text: problem.message, tone: problem.severity == .error ? .error : .warning).textSelection(.enabled)
                }
            }
            if recompiler.isBusy || recompiler.shown?.kind.isPS5 == true {
                ConsoleView(recompiler: recompiler).frame(height: 180)
            }
            Text("A finished package was checked on this Mac only. Whether the game works on the console shows when you play it there.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private struct Problem { var text: String; var section: AppSection? }

    private func problems(_ project: Project) -> [Problem] {
        var found: [Problem] = []
        if !recompiler.hasGame { found.append(Problem(text: "No game executable is chosen.", section: .dashboard)) }
        if recompiler.needsImportPermission { found.append(Problem(text: "This imported project is read only.", section: .recompiler)) }
        if recompiler.sdk == nil { found.append(Problem(text: "The ReXGlue SDK is not set up.", section: .recompiler)) }
        if recompiler.hasGame, !recompiler.hasGeneratedCode { found.append(Problem(text: "There is no generated code yet. The button above makes it.", section: .recompiler)) }
        if recompiler.ps5Kit == nil { found.append(Problem(text: recompiler.needsPS5Setup ? "The PS5 build tools are not set up. See the top of this page." : "The PS5 build tools are ready to use. The button above takes them.")) }
        return found
    }

    private var canRun: Bool { !recompiler.isBusy && recompiler.sdk != nil && recompiler.hasGame && !recompiler.needsImportPermission }

    private func step<Buttons: View>(_ title: String, _ text: String, _ kind: RunKind, done: Bool, @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? .green : .secondary).accessibilityLabel(done ? "Present" : "Not present")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                if let run = recompiler.history.first(where: { $0.kind == kind }) {
                    Text("\(run.outcomeTitle), \(run.startedAt.formatted(date: .abbreviated, time: .shortened))").font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            buttons()
        }
    }
}
