import Foundation
import Observation
import RecompStudioCore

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
}
