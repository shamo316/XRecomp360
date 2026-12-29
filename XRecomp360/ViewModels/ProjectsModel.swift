import Foundation
import Observation
import XRecomp360Core

@MainActor @Observable
final class ProjectsModel {
    private(set) var all: [ProjectSummary] = []
    private(set) var detail: Project?
    var selection: UUID? { didSet { if selection != oldValue { loadDetail() } } }
    var search = ""
    var sortOrder = [KeyPathComparator(\ProjectSummary.displayName, comparator: .localizedStandard)]

    @ObservationIgnored private let store: any ProjectStoring

    init(store: any ProjectStoring) { self.store = store }

    var visible: [ProjectSummary] {
        let matches = search.isEmpty ? all : all.filter {
            $0.displayName.localizedCaseInsensitiveContains(search) || $0.folder.path.localizedCaseInsensitiveContains(search)
        }
        return matches.sorted(using: sortOrder)
    }

    var selected: ProjectSummary? { all.first { $0.id == selection } }

    /// The games in the order of the menu at the top of the pages.
    var byName: [ProjectSummary] { all.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending } }
    /// What a page says when it has no game to show.
    var chooseHint: String { all.isEmpty ? "Create a project for an Xbox 360 game first." : "Choose a game at the top of this page, or create a project." }

    /// The name, with the folder where several projects have the same one.
    func label(_ project: ProjectSummary) -> String {
        all.count { $0.displayName == project.displayName } > 1 ? "\(project.displayName) (\(project.folder.lastPathComponent))" : project.displayName
    }

    func reload() async throws {
        all = try await store.list()
        loadDetail()
    }

    private func loadDetail() {
        guard let id = selection else { detail = nil; return }
        Task {
            let project = try? await store.load(id)
            if selection == id { detail = project }
        }
    }
}

extension ProjectSummary {
    /// Sort keys for the table. A project that was never opened sorts first.
    var lastOpenedKey: Date { lastOpenedAt ?? .distantPast }
    var folderPath: String { folder.path }
    /// The numbers have the same length, so they sort as text.
    var madeKey: String { made?.number ?? "" }
}
