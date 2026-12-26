import RecompStudioCore
import SwiftUI

/// The first page: everything a person needs for a `.pkg`, and nothing else.
struct MakePackageView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                AutomaticPackageView()
                HStack {
                    Text("Each step can also be done alone.").foregroundStyle(.secondary)
                    Button("Show Step by Step") { model.section = .ps5Builder }.buttonStyle(.link).accessibilityIdentifier("ps5.showSteps")
                }
                .font(.callout)
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onAppear { model.ps5.setup.refresh() }
        .task { await model.recompiler.refresh() }
    }
}

/// One button from a game to a `.pkg`, with what the app did on the way.
struct AutomaticPackageView: View {
    @Environment(AppModel.self) private var model

    private var recompiler: RecompilerModel { model.recompiler }
    private var state: RecompilerModel.Automatic? { recompiler.automatic.flatMap { $0.projectID == recompiler.project?.id ? $0 : nil } }

    private var hasChosen: Bool { model.queue.queue.chosen > 0 }

    private var needsSetup: Bool { recompiler.needsPS5Setup || model.ps5.setup.isRunning }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Make a .pkg from Your Game").font(.largeTitle.weight(.semibold)).accessibilityIdentifier("ps5.auto.title")
            Text(needsSetup ? "Set up the tools once on this Mac. After that, choose games and press Start." : recompiler.isBusy ? "Add more games to the queue while the app works." : "Choose one or more games, look them over, and press Start.").font(.title3)
            Text("The package holds your game. It is for your own console, already opened for homebrew, and not for sharing. Sony has not signed it.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if needsSetup { PS5SetupView(setup: model.ps5.setup) }
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        // Only one button at a time is the next step.
                        if hasChosen { chooseButton.buttonStyle(.bordered) } else { chooseButton.buttonStyle(.borderedProminent) }
                        if model.isAskingForDiscs {
                            ProgressView().controlSize(.small)
                            Text("Looking at the games…").foregroundStyle(.secondary)
                        } else if !hasChosen, let project = recompiler.project, recompiler.hasGame, project.origin == .created {
                            Button("Make .pkg from “\(project.displayName)”") { recompiler.makePackage() }.lineLimit(1).truncationMode(.middle).disabled(recompiler.isBusy).accessibilityIdentifier("ps5.auto.active")
                        }
                    }
                    .disabled(needsSetup)
                    .controlSize(.large)
                    Text("\(recompiler.isBusy ? "A game you add now is made only after you press Add to Queue." : "Nothing is made before you press Start.") Several games are made one after another. The app does every step by itself, adds known fixes for the exact game, and repairs code that ReXGlue got wrong where it can. It stops and says why when it cannot. ReXGlue comes with the app and is unpacked the first time.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    // Chosen games have their own switches in the list.
                    if !hasChosen, let project = recompiler.project, recompiler.hasGame, project.origin == .created, recompiler.ps5 != nil {
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Hold “\(project.displayName)” at 30 pictures a second", isOn: Binding(get: { recompiler.ps5State.holdsAt30 }, set: { recompiler.setHoldsAt30($0) }))
                                .disabled(recompiler.isBusy).accessibilityIdentifier("ps5.auto.hold30")
                            Text("Only for a game that runs too fast on the PS5. Then make the .pkg again. A game made for 60 would run slower or less smoothly.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Show PS5 buttons in “\(project.displayName)”", isOn: Binding(get: { recompiler.ps5State.showsPS5Buttons }, set: { recompiler.setShowsPS5Buttons($0) }))
                                .disabled(recompiler.isBusy).accessibilityIdentifier("ps5.auto.buttons")
                            Text("Cross, circle, square and triangle in place of A, B, X and Y, where the game keeps them as pictures that can be found. Turn it off and make the .pkg again if a picture looks wrong.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !hasChosen, recompiler.ps5State.package != nil, recompiler.ps5 != nil {
                        HStack {
                            Button("Repair from game.log…") { model.chooseGameLog() }.disabled(recompiler.isBusy).accessibilityIdentifier("ps5.auto.log")
                            Text("If the game stopped on the PS5, its log can name a function that ReXGlue had missed. The log also shows signs of a game that may run too fast.").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
            if model.queue.queue.items.count > 1 || hasChosen {
                PackageQueueView(queue: model.queue, canStart: !needsSetup && !model.isAskingForDiscs && !recompiler.isCancelling, isBusy: recompiler.isBusy)
            }
            if let state {
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        if let name = recompiler.project?.displayName { Text(name).font(.headline).lineLimit(1).truncationMode(.middle) }
                        progress(state)
                    }
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var chooseButton: some View {
        Button(recompiler.isBusy || hasChosen ? "Add Games…" : "Choose Games…") { model.chooseGames() }
            .disabled(model.isAskingForDiscs).accessibilityIdentifier("ps5.auto.choose")
    }

    @ViewBuilder private func progress(_ state: RecompilerModel.Automatic) -> some View {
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
            Label(note.text, systemImage: note.kind == .fixed ? "wrench.and.screwdriver" : note.kind == .info ? "info.circle" : "exclamationmark.triangle")
                .foregroundStyle(note.kind == .warning ? .orange : Color.primary)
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
