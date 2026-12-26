import RecompStudioCore
import SwiftUI

/// The games in the order they are made: what was found out about each before Start, and what became of it after.
struct PackageQueueView: View {
    @Environment(AppModel.self) private var model
    let queue: PackageQueueModel
    let canStart: Bool
    /// Something is being made, so a game can only get in line.
    let isBusy: Bool

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Games").font(.headline).accessibilityIdentifier("queue.title")
                    Text(summary).foregroundStyle(.secondary).accessibilityIdentifier("queue.summary")
                    Spacer()
                    if queue.queue.hasFinished {
                        Button("Clear Finished") { queue.removeFinished() }.accessibilityIdentifier("queue.clear")
                    }
                    if queue.queue.chosen > 0 {
                        Button(isBusy ? "Add to Queue" : "Start") { queue.start() }
                            .buttonStyle(.borderedProminent).controlSize(.large).disabled(!canStart || !queue.queue.canStart).accessibilityIdentifier("queue.start")
                    }
                }
                ForEach(queue.queue.items) { item in
                    Divider()
                    row(item)
                }
            }
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var summary: String {
        let waiting = queue.queue.waiting, chosen = queue.queue.chosen
        if chosen > 0 {
            return (isBusy ? "\(chosen) not in the queue yet" : "\(chosen) not started") + (waiting > 0 ? ", \(waiting) waiting" : "")
        }
        if queue.isHeld { return "The next game starts when the open sheet is closed and other work has ended" }
        return waiting > 0 ? "\(waiting) waiting" : queue.isRunning ? "Last game" : "Finished"
    }

    private func row(_ item: PackageQueue.Item) -> some View {
        HStack(alignment: .firstTextBaseline) {
            icon(item.state).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                if item.discs[0].count > 1 {
                    Text("Disc \(item.discs.map { String($0.number) }.joined(separator: " and ")) of \(item.discs[0].count)").font(.callout).foregroundStyle(.secondary)
                }
                if item.state != .chosen {
                    Text(text(item.state)).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(item.warnings.enumerated()), id: \.offset) { _, warning in
                    Text(warning).font(.callout).foregroundStyle(.orange).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if item.state == .chosen { details(item) }
            }
            Spacer()
            switch item.state {
            case .running: EmptyView()
            case .chosen, .waiting: Button("Remove") { queue.remove(item.id) }.accessibilityLabel("Remove \(item.name)")
            case .done(let package): Button("Show in Finder") { model.showInFinder(package) }.accessibilityLabel("Show \(item.name) in Finder")
            case .failed, .cancelled: Button("Try Again") { model.retry(item.id) }.accessibilityLabel("Try \(item.name) again")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("queue.item")
    }

    /// The files, a disc that is not there, and the switches, as long as they can be changed.
    @ViewBuilder private func details(_ item: PackageQueue.Item) -> some View {
        ForEach(item.discs.map(\.url).filter { $0.lastPathComponent != item.name }, id: \.self) { url in
            Text(url.lastPathComponent).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(url.path)
        }
        if let missing = item.missingDiscs.first {
            HStack(alignment: .firstTextBaseline) {
                Text("Disc \(item.missingDiscs.map(String.init).joined(separator: " and ")) is left out. The game stops when it asks for it.").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                Button("Add Disc \(missing)…") { model.addMissingDisc(to: item.id) }.controlSize(.small).disabled(model.isAskingForDiscs)
            }
        }
        Toggle("Show PS5 buttons in place of A, B, X and Y", isOn: Binding(get: { item.switches.showsPS5Buttons }, set: { change(item, \.showsPS5Buttons, $0) }))
            .accessibilityIdentifier("queue.buttons")
        Toggle("Hold at 30 pictures a second, only for a game that runs too fast on the PS5", isOn: Binding(get: { item.switches.holdsAt30 }, set: { change(item, \.holdsAt30, $0) }))
            .accessibilityIdentifier("queue.hold30")
    }

    private func change(_ item: PackageQueue.Item, _ key: WritableKeyPath<PackageQueue.Switches, Bool>, _ on: Bool) {
        var switches = item.switches
        switches[keyPath: key] = on
        queue.set(switches, for: item.id)
    }

    @ViewBuilder private func icon(_ state: PackageQueue.State) -> some View {
        switch state {
        case .chosen: Image(systemName: "opticaldisc").foregroundStyle(.secondary)
        case .waiting: Image(systemName: "clock").foregroundStyle(.secondary)
        case .running: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .cancelled: Image(systemName: "stop.circle").foregroundStyle(.secondary)
        }
    }

    private func text(_ state: PackageQueue.State) -> String {
        switch state {
        case .chosen: "Not started"
        case .waiting: "Waiting"
        case .running: "Being made. Cancel stops this game" + (queue.queue.waiting > 0 ? ", and the waiting ones need a new Start" : "")
        case .done(let package): "Ready: \(package.lastPathComponent)"
        case .failed(let error): "\(error.title). \(error.explanation) \(error.suggestion)"
        case .cancelled: "Cancelled"
        }
    }
}
