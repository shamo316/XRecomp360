import XRecomp360Core
import SwiftUI

/// Small updates for games that are on the PS5 already, so that a new version or a switch needs no new `.pkg`.
struct GameUpdatesView: View {
    @Environment(AppModel.self) private var model

    private var updates: GameUpdatesModel { model.gameUpdates }

    var body: some View {
        Group {
            if updates.games.isEmpty, updates.isLoaded {
                ContentUnavailableView {
                    Label("No Finished Games Yet", systemImage: AppSection.gameUpdates.symbol)
                } description: {
                    Text("A game comes here when its .pkg is made. After that, you can renew it on the PS5 with a small update.")
                } actions: {
                    Button("Choose Games…") { model.section = .makePackage }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Small Updates for Your Games").font(.largeTitle.weight(.semibold)).accessibilityIdentifier("updates.title")
                            Text("An update renews a game that is on your PS5 already, with the fixes of this version of the app and the switches below. You copy one small folder instead of installing the whole .pkg again. Your saves stay.")
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        if !updates.isSetUp || model.ps5.setup.isRunning { PS5SetupView(setup: model.ps5.setup, isForUpdates: true) }
                        ForEach(updates.games) { game in
                            GroupBox { row(game).padding(8).frame(maxWidth: .infinity, alignment: .leading) }
                        }
                        Text("An update holds code made from your game. It is for your own console and not for sharing.").font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(24)
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .task(id: Reason(open: model.queue.queue.open, isSettingUp: model.ps5.setup.isRunning)) { await updates.reload(kit: model.recompiler.ps5Kit) }
    }

    /// What can change the list while the page is open.
    private struct Reason: Equatable { var open: Int, isSettingUp: Bool }

    private func row(_ game: UpdatableGame) -> some View {
        let isOpen = model.queue.queue.hasUpdate(of: game.id), isBusy = isOpen || model.isMaking(game.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(game.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    MadeWithLine(made: game.made)
                }
                Spacer()
                if game.refusal != nil {
                    Button("Make .pkg…") { model.remake(game.id) }.disabled(isBusy || model.isAskingForDiscs).accessibilityLabel("Make a .pkg of \(game.name)")
                } else {
                    Button("Make Update") { model.makeUpdate(game) }.buttonStyle(.borderedProminent).disabled(isBusy || !updates.isSetUp || model.recompiler.needsPS5Setup)
                        .accessibilityLabel("Make an update of \(game.name)").accessibilityIdentifier("updates.make")
                }
            }
            if let refusal = game.refusal {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(refusal.title)
                        Text(refusal.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                } icon: { Image(systemName: "shippingbox").foregroundStyle(.orange) }
                .accessibilityElement(children: .combine).accessibilityIdentifier("updates.refusal")
            }
            if game.refusal?.needsFirstPackage != true {
                SwitchToggles(switches: game.switches) { new in model.setSwitches(new, for: game.id) }.disabled(isBusy)
            }
            if isBusy {
                HStack {
                    Text(isOpen ? "Its update is in the Queue." : "This game is being made.").foregroundStyle(.secondary)
                    Button("Show Queue") { model.section = .queue }.buttonStyle(.link)
                }
            } else if let update = game.update, let number = game.number {
                Divider()
                if game.updateIsBehind {
                    Text("The last .pkg or update has other switches. Make Update brings these to the PS5.").foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("updates.behind")
                }
                HStack {
                    StatusBadge(text: "Update \(number) is ready", tone: .good).accessibilityIdentifier("updates.ready")
                    Text(Recompiler.size(update).formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                    Spacer()
                    Button("Send to PS5…") { model.send(update, of: game.id) }.accessibilityLabel("Send the update of \(game.name) to the PS5").accessibilityIdentifier("updates.send")
                    Button("Show in Finder") { model.showInFinder(update) }.accessibilityLabel("Show the update of \(game.name) in Finder")
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("updates.game")
    }
}

/// The switches of a game, on the pages for a new `.pkg` and for an update.
struct SwitchToggles: View {
    let switches: PackageQueue.Switches
    /// What only a whole `.pkg` can change.
    var isForPackage = false
    let change: (PackageQueue.Switches) -> Void

    var body: some View {
        toggle("Show PS5 buttons in place of Xbox buttons", \.showsPS5Buttons, "queue.buttons")
        toggle("Hold at 30 pictures a second, only for a game that runs too fast on the PS5", \.holdsAt30, "queue.hold30")
        if isForPackage {
            toggle("Game title on the PS5 home screen icon", \.namesPicture, "queue.name")
                .help("Off lets the game's own picture fill the icon. The PS5 still shows the title when the game is selected. A game without a picture always gets its title.")
        }
        Text("Sharper picture, smoother edges and frame generation: in the game, hold L1 + R1 + touchpad and choose Picture with R1.")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("queue.picture")
        Text("DualSense triggers and rumble: in the game, hold L1 + R1 + touchpad.").foregroundStyle(.secondary).accessibilityIdentifier("queue.triggers")
    }

    private func toggle(_ title: String, _ key: WritableKeyPath<PackageQueue.Switches, Bool>, _ name: String) -> some View {
        Toggle(title, isOn: Binding(get: { switches[keyPath: key] }, set: { on in
            var new = switches
            new[keyPath: key] = on
            change(new)
        }))
        .accessibilityIdentifier(name)
    }
}
