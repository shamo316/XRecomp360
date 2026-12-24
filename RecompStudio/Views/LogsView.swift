import RecompStudioCore
import SwiftUI

struct LogsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var logs = model.logs
        let entries = logs.visible
        VStack(spacing: 0) {
            if let problem = logs.fileProblem {
                WarningPanel(message: "The log file could not be written: \(problem)", isError: true).padding(12)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(entries) { LogRow(entry: $0) }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Keeps the end in view as lines arrive, until the person scrolls up.
            .defaultScrollAnchor(.bottom)
            .background(.background)
            .overlay {
                if entries.isEmpty {
                    ContentUnavailableView("No Matching Entries", systemImage: "text.alignleft", description: Text("Change the level or the search text."))
                }
            }
            Divider()
            HStack {
                Text("\(entries.count) of \(logs.entries.count) entries since the app started").foregroundStyle(.secondary)
                Spacer()
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .searchable(text: $logs.search, prompt: "Search log")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Level", selection: $logs.minimumLevel) {
                    ForEach(LogLevel.allCases) { level in
                        Text(level == .debug ? "All levels" : level == .error ? "Errors" : "\(level.rawValue.capitalized) and above").tag(level)
                    }
                }
                Button("Copy Shown Entries", systemImage: "doc.on.doc") { logs.copyVisible() }
                    .help("Copy Shown Entries")
                    .disabled(entries.isEmpty)
                Button("Show Log File in Finder", systemImage: "folder") { model.showInFinder(logs.currentFile) }
                    .help("Show Log File in Finder")
            }
        }
    }
}

private struct LogRow: View {
    let entry: LogEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(entry.date.formatted(date: .omitted, time: .standard)).foregroundStyle(.secondary)
            Text(entry.level.rawValue.uppercased()).foregroundStyle(color).frame(width: 64, alignment: .leading)
            Text(entry.category).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
            Text(entry.message).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout.monospaced())
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch entry.level {
        case .debug: .secondary
        case .info: .primary
        case .warning: .orange
        case .error: .red
        }
    }
}
