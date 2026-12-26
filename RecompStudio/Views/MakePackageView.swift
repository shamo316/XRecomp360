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
                            Button("Make “\(project.displayName)” Again…") { model.chooseAgain() }.lineLimit(1).truncationMode(.middle).disabled(recompiler.isBusy).accessibilityIdentifier("ps5.auto.active")
                        }
                    }
                    .disabled(needsSetup)
                    .controlSize(.large)
                    Text("\(recompiler.isBusy ? "A game gets in line when you press Add to Queue." : "Nothing is made before you press Start. The games then move to the Queue page.") The app does every step by itself, adds known fixes for the exact game, and repairs code that ReXGlue got wrong where it can. It stops and says why when it cannot. ReXGlue comes with the app and is unpacked the first time.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !hasChosen, recompiler.ps5State.package != nil, recompiler.ps5 != nil {
                        HStack {
                            Button("Repair from game.log…") { model.chooseGameLog() }.disabled(recompiler.isBusy).accessibilityIdentifier("ps5.auto.log")
                            Text("If the game stopped on the PS5, its log can name a function that ReXGlue had missed. The log also shows signs of a game that may run too fast.").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
            if hasChosen {
                ChosenGamesView(queue: model.queue, canStart: !needsSetup && !model.isAskingForDiscs && !recompiler.isCancelling, isBusy: recompiler.isBusy)
            }
            if model.queue.isRunning || recompiler.automatic?.isRunning == true { NowMakingView() }
        }
    }

    private var chooseButton: some View {
        Button(recompiler.isBusy || hasChosen ? "Add Games…" : "Choose Games…") { model.chooseGames() }
            .disabled(model.isAskingForDiscs).accessibilityIdentifier("ps5.auto.choose")
    }
}

/// One line about the queue, so that the page for choosing games stays free.
struct NowMakingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        GroupBox {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Making “\(model.queue.queue.running?.name ?? model.recompiler.project?.displayName ?? "the game")”").lineLimit(1).truncationMode(.middle)
                    Text([model.recompiler.automatic?.step.title, waiting].compactMap { $0 }.joined(separator: ", ")).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Show Queue") { model.section = .queue }.accessibilityIdentifier("ps5.showQueue")
            }
            .padding(8)
        }
    }

    private var waiting: String? { model.queue.queue.waiting > 0 ? "\(model.queue.queue.waiting) waiting" : nil }
}
