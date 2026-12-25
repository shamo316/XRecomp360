import RecompStudioCore
import SwiftUI

/// The chosen games in the order they are made, with what became of each.
struct PackageQueueView: View {
    @Environment(AppModel.self) private var model
    let queue: PackageQueueModel
    let canStart: Bool

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Queue").font(.headline).accessibilityIdentifier("queue.title")
                    Text(summary).foregroundStyle(.secondary).accessibilityIdentifier("queue.summary")
                    Spacer()
                    if queue.isPaused {
                        Button("Continue") { queue.start() }.disabled(!canStart).accessibilityIdentifier("queue.continue")
                    }
                    if queue.queue.hasFinished {
                        Button("Clear Finished") { queue.removeFinished() }.accessibilityIdentifier("queue.clear")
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
        let waiting = queue.queue.waiting
        if queue.isHeld { return "The next game starts when the open sheet is closed and other work has ended" }
        if queue.isPaused { return "Paused, \(waiting) waiting" }
        return waiting > 0 ? "\(waiting) waiting" : queue.isRunning ? "Last game" : "Finished"
    }

    private func row(_ item: PackageQueue.Item) -> some View {
        HStack(alignment: .firstTextBaseline) {
            icon(item.state).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                if item.discs[0].count > 1 {
                    Text("Disc \(item.discs.map { String($0.number) }.joined(separator: ", ")) of \(item.discs[0].count)").font(.callout).foregroundStyle(.secondary)
                }
                Text(text(item.state)).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(item.warnings.enumerated()), id: \.offset) { _, warning in
                    Text(warning).font(.callout).foregroundStyle(.orange).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            switch item.state {
            case .running: EmptyView()
            case .waiting: Button("Remove") { queue.remove(item.id) }.accessibilityLabel("Remove \(item.name)")
            case .done(let package): Button("Show in Finder") { model.showInFinder(package) }.accessibilityLabel("Show \(item.name) in Finder")
            case .failed, .cancelled: Button("Try Again") { queue.retry(item.id) }.accessibilityLabel("Try \(item.name) again")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("queue.item")
    }

    @ViewBuilder private func icon(_ state: PackageQueue.State) -> some View {
        switch state {
        case .waiting: Image(systemName: "clock").foregroundStyle(.secondary)
        case .running: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .cancelled: Image(systemName: "stop.circle").foregroundStyle(.secondary)
        }
    }

    private func text(_ state: PackageQueue.State) -> String {
        switch state {
        case .waiting: "Waiting"
        case .running: "Being made. Cancel stops this game and pauses the queue"
        case .done(let package): "Ready: \(package.lastPathComponent)"
        case .failed(let error): "\(error.title). \(error.explanation) \(error.suggestion)"
        case .cancelled: "Cancelled"
        }
    }
}
