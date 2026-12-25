import RecompStudioCore
import SwiftUI

struct ProjectsView: View {
    @Environment(AppModel.self) private var model
    @State private var removing: ProjectSummary?

    var body: some View {
        @Bindable var projects = model.projects
        VSplitView {
            table
                .frame(minHeight: 180, maxHeight: .infinity)
                .layoutPriority(1)
            if let summary = projects.selected {
                ProjectDetailView(summary: summary, project: projects.detail, remove: { removing = summary })
                    .frame(minHeight: 170, idealHeight: 240, maxHeight: 340)
            }
        }
        .searchable(text: $projects.search, prompt: "Search projects")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("New Project", systemImage: "plus") { model.newProject() }
                    .help("New Project")
                    .accessibilityIdentifier("projects.new")
                Button("Open Existing Project", systemImage: "folder.badge.plus") { model.openExistingProject() }
                    .help("Open Existing Project")
                Button("Import ReXGlue Project", systemImage: "square.and.arrow.down") { model.importProject() }
                    .help("Import ReXGlue Project")
                Button("Free Up Space", systemImage: "externaldrive.badge.minus") { model.findLeftovers() }
                    .help("Remove Unpacked Games That a Finished .pkg Holds")
                    .disabled(model.recompiler.isBusy)
                    .accessibilityIdentifier("projects.freeSpace")
            }
        }
        .alert(
            model.cleanup.map { $0.projects.isEmpty ? "Nothing to Remove" : "Remove unpacked game files of up to \($0.bytes.formatted(.byteCount(style: .file)))?" } ?? "",
            isPresented: Binding(get: { model.cleanup != nil }, set: { if !$0 { model.cleanup = nil } }),
            presenting: model.cleanup
        ) { cleanup in
            if cleanup.projects.isEmpty { Button("OK") {} } else {
                Button("Remove", role: .destructive) { model.removeLeftovers(cleanup) }
                Button("Cancel", role: .cancel) {}
            }
        } message: { Text(explain($0)) }
        .confirmationDialog(
            "Remove “\(removing?.displayName ?? "")” from the list?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { summary in
            Button("Remove from List") { model.remove(summary.id) }
        } message: { summary in
            Text("No files are deleted. You can add the project again with Open Existing Project. Its folder is \(summary.folder.path).")
        }
    }

    private func explain(_ cleanup: AppModel.Cleanup) -> String {
        var parts: [String] = []
        if cleanup.projects.isEmpty { parts.append("There are no unpacked games that a finished .pkg holds.") } else {
            parts.append(Self.lines(cleanup.projects.map { "\($0.name): \($0.bytes.formatted(.byteCount(style: .file)))" }))
            parts.append("Your disc images, packages, settings and logs stay, and so does what was compiled. The app unpacks a game again when it needs it.")
        }
        if !cleanup.kept.isEmpty { parts.append("These stay:\n" + Self.lines(cleanup.kept.map { "\($0.name): \($0.reason)" })) }
        return parts.joined(separator: "\n\n")
    }

    private static func lines(_ all: [String]) -> String { (all.prefix(8) + (all.count > 8 ? ["and \(all.count - 8) more"] : [])).joined(separator: "\n") }

    private var table: some View {
        @Bindable var projects = model.projects
        return Table(projects.visible, selection: $projects.selection, sortOrder: $projects.sortOrder) {
            TableColumn("Name", value: \.displayName) { project in
                HStack(spacing: 6) {
                    Text(project.displayName).lineLimit(1)
                    if model.dashboard.project?.id == project.id {
                        Text("Active")
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .background(.tint.opacity(0.2), in: .capsule)
                    }
                }
            }
            .width(min: 160, ideal: 240)
            TableColumn("Game File", value: \.statusLabel) { StatusBadge(text: $0.statusLabel, tone: $0.statusTone) }
                .width(min: 120, ideal: 150)
            TableColumn("Last Opened", value: \.lastOpenedKey) { project in
                Text(project.lastOpenedAt?.formatted(date: .abbreviated, time: .shortened) ?? "Never")
            }
            .width(min: 120, ideal: 150)
            TableColumn("Folder", value: \.folderPath) { project in
                Text(project.folder.path).lineLimit(1).truncationMode(.middle).help(project.folder.path)
            }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let id = ids.first, let summary = projects.all.first(where: { $0.id == id }) {
                Button("Make Active") { model.makeActive(id) }
                Button("Edit…") { model.edit(id) }
                Button("Show in Finder") { model.showInFinder(summary.folder) }
                Divider()
                Button("Remove from List…") { removing = summary }
            }
        } primaryAction: { ids in
            if let id = ids.first { model.makeActive(id) }
        }
        .overlay {
            if projects.all.isEmpty {
                ContentUnavailableView {
                    Label("No Projects", systemImage: "folder")
                } description: {
                    Text("Create a project for an Xbox 360 game, or import a ReXGlue project.")
                } actions: {
                    Button("New Project…") { model.newProject() }
                }
            } else if projects.visible.isEmpty {
                ContentUnavailableView.search(text: projects.search)
            }
        }
    }
}
