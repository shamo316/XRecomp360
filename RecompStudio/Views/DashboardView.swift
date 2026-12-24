import RecompStudioCore
import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let project = model.dashboard.project {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header(project)
                    warnings
                    executable(project)
                    statistics
                    history
                }
                .padding(24)
                .frame(maxWidth: 1_000, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        } else {
            ContentUnavailableView {
                Label("No Active Project", systemImage: "folder")
            } description: {
                Text("Create a project, or make one active in Projects.")
            } actions: {
                Button("New Project…") { model.newProject() }.buttonStyle(.borderedProminent)
                Button("Import ReXGlue Project…") { model.importProject() }
                if !model.projects.all.isEmpty { Button("Show Projects") { model.section = .projects } }
            }
        }
    }

    private func header(_ project: Project) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(project.displayName)
                    .font(.largeTitle.weight(.semibold))
                    .accessibilityIdentifier("dashboard.projectName")
                if !project.details.isEmpty { Text(project.details).foregroundStyle(.secondary) }
                Text(project.folder.path).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
            Button("Edit…") { model.edit(project.id) }
            Button("Show in Finder") { model.showInFinder(project.folder) }
        }
    }

    @ViewBuilder private var warnings: some View {
        let warnings = model.dashboard.warnings(model.analyzer.snapshot)
        if !warnings.isEmpty {
            VStack(spacing: 8) {
                ForEach(warnings) { warning in
                    WarningPanel(message: warning.message) {
                        ForEach(warning.actions, id: \.self) { action in
                            switch action {
                            case .chooseGame: Button("Choose Game…") { model.chooseGameSource() }
                            case .chooseExecutable: Button("Choose Executable…") { model.chooseExecutable() }
                            case .acceptCurrent: Button("Use This File") { model.acceptCurrentSource() }
                            }
                        }
                        .disabled(model.dashboard.isReading)
                    }
                }
            }
        }
    }

    private func executable(_ project: Project) -> some View {
        GroupBox("Game") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                row("Location", project.gameSource?.url.path ?? "Not chosen")
                if let game = project.gameSource { row("Kind", game.kind.label) }
                row("Executable", project.entrypointPath ?? "Not chosen")
                GridRow {
                    Text("Status").foregroundStyle(.secondary)
                    status
                }
                if case .unchanged(let source) = model.dashboard.source { record(source) }
                if case .changed(let recorded, let current) = model.dashboard.source {
                    row("Recorded", describe(recorded), monospaced: true)
                    row("Current", describe(current), monospaced: true)
                }
                if let version = project.sdkVersion { row("ReXGlue version", version) }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func record(_ source: SourceFile) -> some View {
        row("Size", "\(source.byteCount.formatted()) bytes")
        if let hash = source.sha256 {
            row("SHA-256", hash, monospaced: true)
        } else {
            row("Modified", source.modifiedAt.formatted(date: .abbreviated, time: .shortened))
            row("SHA-256", "Not calculated for packages and disc images")
        }
        row("Recorded", source.recordedAt.formatted(date: .abbreviated, time: .shortened))
    }

    private func describe(_ file: SourceFile) -> String {
        file.sha256 ?? "\(file.byteCount.formatted()) bytes, modified \(file.modifiedAt.formatted(date: .abbreviated, time: .standard))"
    }

    private func row(_ title: String, _ value: String, monospaced: Bool = false) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value)
                .font(monospaced ? .body.monospaced() : .body)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var status: some View {
        let dashboard = model.dashboard
        if dashboard.isReading {
            HStack {
                if let progress = dashboard.reading, progress.totalBytes > 0 {
                    ProgressView(value: Double(progress.bytesRead), total: Double(progress.totalBytes)).frame(width: 160)
                    Text("Reading \(progress.bytesRead.formatted(.byteCount(style: .file))) of \(progress.totalBytes.formatted(.byteCount(style: .file)))").monospacedDigit()
                } else {
                    ProgressView().controlSize(.small)
                    Text("Checking the game file")
                }
                Button("Cancel") { dashboard.cancelRead() }
            }
        } else if let problem = dashboard.checkError {
            HStack {
                StatusBadge(text: problem, tone: .warning)
                Button("Check Again") { dashboard.checkSource() }
            }
        } else {
            switch dashboard.source {
            case .unchanged:
                HStack {
                    StatusBadge(text: "Unchanged since it was recorded", tone: .good).accessibilityIdentifier("dashboard.unchanged")
                    Button("Check Again") { dashboard.checkSource() }
                }
            case .changed: StatusBadge(text: "Changed since it was recorded", tone: .warning)
            case .missing: StatusBadge(text: "File missing", tone: .warning)
            case .unreadable: StatusBadge(text: "File cannot be read", tone: .error)
            case .notChosen, nil: StatusBadge(text: "No game file to check", tone: .neutral)
            }
        }
    }

    private var statistics: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recompilation").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
                ForEach(model.dashboard.statistics(model.analyzer.snapshot)) { StatTile(title: $0.title, value: $0.value) }
            }
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Build History").font(.headline)
                if model.dashboard.builds.isEmpty { Text("No builds recorded.").foregroundStyle(.secondary) }
                ForEach(model.dashboard.builds) { RunRow(run: $0) }
                Button("Open Recompiler") { model.section = .recompiler }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Recent Events").font(.headline)
                ForEach(model.dashboard.events) { event in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(event.at.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(.secondary).monospacedDigit()
                        Text(event.message).textSelection(.enabled)
                    }
                }
            }
        }
    }
}
