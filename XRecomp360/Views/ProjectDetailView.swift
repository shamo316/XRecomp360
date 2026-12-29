import XRecomp360Core
import SwiftUI

struct ProjectDetailView: View {
    @Environment(AppModel.self) private var model
    let summary: ProjectSummary
    let project: Project?
    let remove: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(summary.displayName).font(.title3.weight(.semibold)).lineLimit(1)
                    Spacer()
                    if case .ready = summary.state {
                        Button("Make Active") { model.makeActive(summary.id) }
                            .disabled(model.dashboard.project?.id == summary.id)
                        Button("Edit…") { model.edit(summary.id) }
                    }
                    Button("Show in Finder") { model.showInFinder(summary.folder) }
                    Button("Remove…", action: remove)
                }
                if case .unavailable(let reason) = summary.state {
                    WarningPanel(message: "\(reason) If you moved the project, use Open Existing Project to choose its new folder.", isError: true)
                }
                if let made = summary.made { MadeWithLine(made: made) }
                if let project, project.id == summary.id {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                        row("Description", project.details.isEmpty ? "None" : project.details)
                        row("ReXGlue name", project.rexName)
                        if let folder = project.rexProjectFolder { row("Imported from", folder.path) }
                        if let version = project.sdkVersion { row("ReXGlue version", version) }
                        row("Game", project.gameSource.map { "\($0.url.path) (\($0.kind.label))" } ?? "Not chosen")
                        row("Executable", project.entrypointPath ?? "Not chosen")
                        row("Output folder", project.outputFolder.path)
                        row("Created", project.createdAt.formatted(date: .abbreviated, time: .shortened))
                        row("Changed", project.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}
