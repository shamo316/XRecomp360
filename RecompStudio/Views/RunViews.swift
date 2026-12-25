import RecompStudioCore
import SwiftUI

extension ToolRun {
    var tone: StatusBadge.Tone {
        switch outcome {
        case .succeeded: isForced ? .warning : .good
        case .failed: .error
        case .running, .cancelled: .neutral
        case .interrupted: .warning
        }
    }

    var durationText: String? {
        duration.map { Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, fractionalPart: .show(length: $0 < 60 ? 1 : 0))) }
    }
}

/// One run in a history list.
struct RunRow: View {
    let run: ToolRun

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(run.startedAt.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary).monospacedDigit()
            Text(run.kind.title + (run.configuration.map { ", \($0.title)" } ?? ""))
            StatusBadge(text: run.outcomeTitle, tone: run.tone)
            if let duration = run.durationText { Text(duration).foregroundStyle(.secondary).monospacedDigit() }
            if run.errorCount > 0 { Text("^[\(run.errorCount) error](inflect: true)").foregroundStyle(.red) }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// The time since a start, counted by the clock and not estimated.
struct ElapsedTime: View {
    let start: Date

    var body: some View {
        TimelineView(.periodic(from: start, by: 1)) { context in
            Text(Duration.seconds(max(0, context.date.timeIntervalSince(start))).formatted(.time(pattern: .minuteSecond)))
                .monospacedDigit()
                .accessibilityIdentifier("recompiler.elapsed")
        }
    }
}

/// What a running tool says it is doing.
struct ActivityLine: View {
    let recompiler: RecompilerModel

    var body: some View {
        if let start = recompiler.startedAt {
            HStack(spacing: 10) {
                if let bytes = recompiler.setupBytes, let total = bytes.total {
                    ProgressView(value: Double(min(bytes.done, total)), total: Double(total)).frame(width: 120)
                } else if let step = recompiler.activity?.step, let total = recompiler.activity?.totalSteps, total > 0 {
                    ProgressView(value: Double(min(step, total)), total: Double(total)).frame(width: 120)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(text).lineLimit(1).truncationMode(.middle)
                Spacer()
                ElapsedTime(start: start)
                Button("Cancel") { recompiler.cancel() }
                    .disabled(recompiler.isCancelling)
                    .accessibilityIdentifier("recompiler.cancel")
            }
        }
    }

    private var text: String {
        if recompiler.isCancelling { return "Stopping" }
        var parts: [String] = []
        if let step = recompiler.setupStep { parts.append(step) }
        if let automatic = recompiler.automatic, automatic.isRunning, recompiler.shown?.outcome != .running, recompiler.setupStep == nil {
            parts.append(automatic.step.title)
        } else if let run = recompiler.shown, recompiler.setupStep == nil { parts.append(run.kind.title) }
        if let bytes = recompiler.setupBytes {
            parts.append(bytes.done.formatted(.byteCount(style: .file)) + (bytes.total.map { " of \($0.formatted(.byteCount(style: .file)))" } ?? ""))
        }
        if let activity = recompiler.activity {
            parts.append(activity.operation + (activity.step.flatMap { step in activity.totalSteps.map { " (\(step) of \($0))" } } ?? ""))
        }
        return parts.isEmpty ? "Checking the game file" : parts.joined(separator: ": ")
    }
}

/// The output of a tool as it was printed.
struct ConsoleView: View {
    let recompiler: RecompilerModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if recompiler.hiddenLines > 0 {
                    Text("\(recompiler.hiddenLines) earlier lines are in the log file.").foregroundStyle(.secondary)
                }
                ForEach(recompiler.console) { item in
                    Text(item.line.text.isEmpty ? " " : item.line.text)
                        .foregroundStyle(item.line.source == .app ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.callout.monospaced())
            .textSelection(.enabled)
            .padding(10)
        }
        .defaultScrollAnchor(.bottom)
        .background(.background)
        .accessibilityIdentifier("recompiler.console")
    }
}
