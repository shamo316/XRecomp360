import XRecomp360Core
import SwiftUI

/// What happens after Start: the game that is being made, the ones that wait for their turn, and what became of the others.
struct QueueView: View {
    @Environment(AppModel.self) private var model

    private var recompiler: RecompilerModel { model.recompiler }
    private var queue: PackageQueueModel { model.queue }
    private var finished: [PackageQueue.Item] { queue.queue.finished }

    /// The run that is going on, or the last one when it was not in the queue.
    private var shown: RecompilerModel.Automatic? { recompiler.automatic.flatMap { $0.isRunning || !$0.isFromQueue ? $0 : nil } }

    var body: some View {
        if shown == nil, !queue.isRunning, queue.queue.next.isEmpty, finished.isEmpty {
            ContentUnavailableView {
                Label("The Queue Is Empty", systemImage: AppSection.queue.symbol)
            } description: {
                Text("Games come here when you press Start on the Make .pkg page.")
            } actions: {
                Button("Choose Games…") { model.section = .makePackage }
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let shown { now(shown) }
                    if queue.isHeld {
                        Text("The next game starts when the open sheet is closed and other work has ended.").foregroundStyle(.secondary)
                    }
                    if !queue.queue.next.isEmpty {
                        list("Up Next", queue.queue.next) {
                            if queue.queue.held > 0 {
                                Text(queue.isFromLastTime ? "Kept from the last time" : "Held after Cancel").foregroundStyle(.secondary)
                                Button("Continue") { queue.resume() }
                                    .buttonStyle(.borderedProminent).disabled(recompiler.isCancelling).accessibilityIdentifier("queue.continue")
                            }
                        }
                    }
                    if !finished.isEmpty {
                        list("Finished", finished) {
                            Button("Clear Finished") { queue.removeFinished() }.accessibilityIdentifier("queue.clear")
                        }
                        Text("Finished games were checked on this Mac only. Play them on the PS5 to find out whether they start, look right and run at the right speed.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(24)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func now(_ state: RecompilerModel.Automatic) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(state.isRunning ? "Now" : state.isUpdate ? "Last Update" : "Last Repair").font(.title3.weight(.semibold))
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    Text(nowName).font(.headline).lineLimit(1).truncationMode(.middle).accessibilityIdentifier("queue.now")
                    progress(state)
                }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var nowName: String {
        guard let item = queue.queue.running else { return recompiler.project?.displayName ?? "" }
        return item.update == nil ? item.name : "Update for \(item.name)"
    }

    private func list(_ title: String, _ items: [PackageQueue.Item], @ViewBuilder action: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.title3.weight(.semibold))
                Spacer()
                action()
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(items) { item in
                        if item.id != items.first?.id { Divider() }
                        row(item)
                    }
                }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func row(_ item: PackageQueue.Item) -> some View {
        HStack(alignment: .firstTextBaseline) {
            icon(item.state).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.update == nil ? item.name : "Update for \(item.name)").lineLimit(1).truncationMode(.middle)
                DiscLine(item: item)
                if let text = text(item) {
                    Text(text).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if let made = item.made { MadeWithLine(made: made) }
                ForEach(Array(item.warnings.enumerated()), id: \.offset) { _, warning in
                    Text(warning).font(.callout).foregroundStyle(.orange).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            switch item.state {
            case .running, .chosen: EmptyView()
            case .waiting, .held: Button("Remove") { queue.remove(item.id) }.accessibilityLabel("Remove \(item.name)")
            case .done(let package):
                if let id = item.update { Button("Send to PS5…") { model.send(package, of: id) }.accessibilityLabel("Send the update of \(item.name) to the PS5") }
                Button("Show in Finder") { model.showInFinder(package) }.accessibilityLabel("Show \(item.name) in Finder")
            case .failed:
                if let log = item.log { Button("Show Log File") { model.showInFinder(log) } }
                Button("Try Again") { model.retry(item.id) }.accessibilityLabel("Try \(item.name) again")
            case .cancelled: Button("Try Again") { model.retry(item.id) }.accessibilityLabel("Try \(item.name) again")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("queue.item")
    }

    private static func updateText(_ update: URL) -> String {
        "\(Recompiler.size(update).formatted(.byteCount(style: .file))). Send it with Send to PS5. Or close the game, copy the folder inside to \(PS5Output.updatesOnConsole) on the PS5 and leave it there. The file in it says how."
    }

    private func updateHint(_ update: URL) -> some View { Text(Self.updateText(update)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }

    @ViewBuilder private func icon(_ state: PackageQueue.State) -> some View {
        switch state {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .cancelled: Image(systemName: "stop.circle").foregroundStyle(.secondary)
        case .held: Image(systemName: "pause.circle").foregroundStyle(.secondary)
        case .chosen, .waiting, .running: Image(systemName: "clock").foregroundStyle(.secondary)
        }
    }

    private func text(_ item: PackageQueue.Item) -> String? {
        switch item.state {
        case .chosen, .waiting, .held, .running: nil
        case .done(let update) where item.update != nil: Self.updateText(update)
        case .done(let package):
            package.lastPathComponent + ((try? package.resourceValues(forKeys: [.fileSizeKey]).fileSize).map {
                ", \(Int64($0).formatted(.byteCount(style: .file))). Needs about \(PS5Output.spaceToInstall(Int64($0)).formatted(.byteCount(style: .file))) of free space on the PS5"
            } ?? "")
        case .failed(let error): "\(error.title). \(error.explanation) \(error.suggestion)"
        case .cancelled: "Cancelled. Try Again goes on with what is there"
        }
    }

    @ViewBuilder private func progress(_ state: RecompilerModel.Automatic) -> some View {
        ForEach(state.isUpdate ? AutomaticStep.forUpdate : AutomaticStep.forPackage) { step in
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
        if state.isUpdate, let update = state.package {
            HStack {
                StatusBadge(text: "The update is ready", tone: .good).accessibilityIdentifier("ps5.update.ready")
                Button("Send to PS5…") { model.send(update, of: state.projectID) }
                Button("Show in Finder") { model.showInFinder(update) }
            }
            updateHint(update)
        } else if let package = state.package {
            HStack {
                StatusBadge(text: "The .pkg is ready", tone: .good).accessibilityIdentifier("ps5.auto.ready")
                Button("Show in Finder") { model.showInFinder(package) }
            }
            if recompiler.project?.id == state.projectID, let made = recompiler.ps5State.made { MadeWithLine(made: made) }
            if let size = try? package.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                Text("\(package.lastPathComponent), \(Int64(size).formatted(.byteCount(style: .file))). Estimated free space needed on the PS5: \(PS5Output.spaceToInstall(Int64(size)).formatted(.byteCount(style: .file))).")
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            Text("It was checked on this Mac only. The app cannot tell whether the game starts, looks right or runs at the right speed. Play it on the PS5 to find out.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
