import XRecomp360Core
import SwiftUI

/// The games that were chosen and not started: what was found out about each, and its switches.
struct ChosenGamesView: View {
    @Environment(AppModel.self) private var model
    let queue: PackageQueueModel
    let canStart: Bool
    /// Something is being made, so a game can only get in line.
    let isBusy: Bool

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Chosen Games").font(.headline).accessibilityIdentifier("queue.title")
                    Spacer()
                    Button(isBusy ? "Add to Queue" : "Start") { model.startChosen() }
                        .buttonStyle(.borderedProminent).controlSize(.large).disabled(!canStart || !queue.queue.canStart).accessibilityIdentifier("queue.start")
                }
                ForEach(queue.queue.items.filter { $0.state == .chosen }) { item in
                    Divider()
                    row(item)
                }
            }
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ item: PackageQueue.Item) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "opticaldisc").foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                DiscLine(item: item)
                ForEach(Array(item.warnings.enumerated()), id: \.offset) { _, warning in
                    Text(warning).font(.callout).foregroundStyle(.orange).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                details(item)
            }
            Spacer()
            Button("Remove") { queue.remove(item.id) }.accessibilityLabel("Remove \(item.name)")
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
        addOns(item)
        Toggle("Show PS5 buttons in place of A, B, X and Y", isOn: Binding(get: { item.switches.showsPS5Buttons }, set: { change(item, \.showsPS5Buttons, $0) }))
            .accessibilityIdentifier("queue.buttons")
        Toggle("Hold at 30 pictures a second, only for a game that runs too fast on the PS5", isOn: Binding(get: { item.switches.holdsAt30 }, set: { change(item, \.holdsAt30, $0) }))
            .accessibilityIdentifier("queue.hold30")
        Toggle("Sharper picture, more work for the PS5's graphics", isOn: Binding(get: { item.switches.sharpensPicture }, set: { change(item, \.sharpensPicture, $0) }))
            .accessibilityIdentifier("queue.sharp")
        Toggle("Smoother edges, small text gets a little softer", isOn: Binding(get: { item.switches.smoothsEdges }, set: { change(item, \.smoothsEdges, $0) }))
            .accessibilityIdentifier("queue.edges")
    }

    /// The add-ons that go into the package. Files and whole folders can be chosen together.
    @ViewBuilder private func addOns(_ item: PackageQueue.Item) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(item.addOns.isEmpty ? "Add-ons (DLC): none" : "Add-ons (DLC): \(item.addOns.count), \(item.addOns.reduce(0) { $0 + $1.byteCount }.formatted(.byteCount(style: .file)))")
            Button("Add…") { model.addAddOns(to: item.id) }.controlSize(.small).disabled(model.isAskingForDiscs)
                .help("Choose several files, or a folder with all of them. They go into the .pkg, and the game finds them installed.")
                .accessibilityLabel("Add add-ons to \(item.name)").accessibilityIdentifier("queue.addAddOns")
        }
        ForEach(item.addOns) { addOn in
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "puzzlepiece.extension").foregroundStyle(.secondary).accessibilityHidden(true)
                Text("\(addOn.name), \(addOn.byteCount.formatted(.byteCount(style: .file)))").font(.callout).lineLimit(1).truncationMode(.middle).help(addOn.url.path)
                Button("Remove", systemImage: "xmark.circle") { queue.removeAddOn(addOn.id, from: item.id) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Make the .pkg without this add-on. A save may need it.").accessibilityLabel("Remove \(addOn.name)")
            }
            .padding(.leading, 12)
            .accessibilityElement(children: .contain).accessibilityIdentifier("queue.addOn")
        }
    }

    private func change(_ item: PackageQueue.Item, _ key: WritableKeyPath<PackageQueue.Switches, Bool>, _ on: Bool) {
        var switches = item.switches
        switches[keyPath: key] = on
        queue.set(switches, for: item.id)
    }
}

struct DiscLine: View {
    let item: PackageQueue.Item

    var body: some View {
        if item.discs[0].count > 1 {
            Text("Disc \(item.discs.map { String($0.number) }.joined(separator: " and ")) of \(item.discs[0].count)").font(.callout).foregroundStyle(.secondary)
        }
    }
}
