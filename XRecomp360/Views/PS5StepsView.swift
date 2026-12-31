import XRecomp360Core
import SwiftUI

/// The three steps from the active project to a `.pkg`. Their runs share the output and history of the Recompiler page.
struct PS5StepsView: View {
    @Environment(AppModel.self) private var model
    @State private var title = ""
    @State private var appID = ""

    private var recompiler: RecompilerModel { model.recompiler }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Step by Step").font(.title2.weight(.semibold))
                Spacer()
                Button("Do It All in One Step") { model.section = .makePackage }.accessibilityIdentifier("ps5.showAuto")
            }
            if let project = recompiler.project, let output = recompiler.ps5 {
                GroupBox { steps(project, output).padding(8).frame(maxWidth: .infinity, alignment: .leading) }
            } else {
                HStack {
                    Text(model.projects.chooseHint)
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
                    .help("PPSA and five digits. Each game on your console needs its own. A game with another id is another app for the console. It takes over the saves of the same game at its first start and then keeps its own.")
                Button("Save") { recompiler.setPS5(title: title, appID: appID) }.disabled(title == output.title && appID == output.appID)
                Divider().frame(height: 16)
                Button(state.hasIcon ? "Change Icon…" : "Choose Icon…") { recompiler.choosePS5Icon() }
                if state.hasIcon { Button("Use the Game's Picture") { recompiler.removePS5Icon() } }
            }
            .textFieldStyle(.roundedBorder)
            .disabled(recompiler.isBusy)
            if !state.hasIcon {
                Toggle("Show the game title on the PS5 home screen picture", isOn: Binding(get: { state.namesPicture }, set: { recompiler.setNamesPicture($0) }))
                    .disabled(recompiler.isBusy).accessibilityIdentifier("ps5.namesPicture").help("For the next .pkg. Only step 3 is needed again.")
            }
            step("1. Game files", state.hasGame ? output.game.path : state.package != nil ? "Removed after the .pkg was made. Step 3 unpacks them again" : "Copies the files out of your disc image, package or folder, which stays as it is", .ps5Files, done: state.hasGame) {
                Button(state.hasGame ? "Unpack Again" : "Unpack") { recompiler.unpackForPS5() }.accessibilityIdentifier("ps5.unpack").disabled(!canRun)
            }
            step("2. PS5 program", "Compiles the generated code for the PS5. The first build of a game can take long", .ps5Build, done: state.hasProgram) {
                Button("Build") { recompiler.buildForPS5() }.accessibilityIdentifier("ps5.build").disabled(!canRun || recompiler.ps5Kit == nil || !recompiler.hasGeneratedCode)
            }
            step("3. Package", state.package?.lastPathComponent ?? "Packs the game and checks the result", .ps5Package, done: state.package != nil) {
                Button("Make .pkg") { recompiler.packageForPS5() }.accessibilityIdentifier("ps5.package").disabled(!canRun || recompiler.ps5Kit == nil || !state.hasProgram)
                if let package = state.package { Button("Show in Finder") { model.showInFinder(package) } }
            }
            if let made = state.made { MadeWithLine(made: made) }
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
        if recompiler.hasGame, !recompiler.hasGeneratedCode { found.append(Problem(text: "There is no generated code. The Make .pkg page makes it.", section: .makePackage)) }
        if recompiler.ps5Kit == nil { found.append(Problem(text: recompiler.needsPS5Setup ? "The PS5 build tools are not set up." : "The PS5 build tools are ready to use. The Make .pkg page takes them.", section: .makePackage)) }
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
