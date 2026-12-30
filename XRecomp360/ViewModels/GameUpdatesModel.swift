import Foundation
import Observation
import XRecomp360Core

/// The finished games, for making small updates of them. The queue does the work.
@MainActor @Observable
final class GameUpdatesModel {
    private(set) var games: [UpdatableGame] = []
    private(set) var isLoaded = false
    /// False when the setup lacks the tool that only updates need.
    private(set) var isSetUp = true

    @ObservationIgnored private let store: any ProjectStoring

    init(store: any ProjectStoring) { self.store = store }

    func reload(kit: PS5Kit?) async {
        let store = store
        let found = await Task.detached {
            var found: [UpdatableGame] = []
            for summary in (try? await store.list()) ?? [] {
                if let project = try? await store.load(summary.id), let game = UpdatableGame(project, finished: await store.packageFinished(project)) { found.append(game) }
            }
            return found.sorted(by: UpdatableGame.isBefore)
        }.value
        if found != games { games = found }
        isSetUp = kit?.makesUpdates ?? true
        isLoaded = true
    }

    /// The page shows it at once, because a slider that is moved gives many values one after another.
    func show(_ switches: PackageQueue.Switches, for id: UUID) {
        if let index = games.firstIndex(where: { $0.id == id }) { games[index].switches = switches }
    }

    /// Writes what the page shows by now, so that the last value counts, in whichever order the writes come.
    func keepSwitches(of id: UUID) async throws {
        let project = try await store.load(id)
        defer { if let index = games.firstIndex(where: { $0.id == id }), let game = UpdatableGame(project, finished: games[index].finished) { games[index] = game } }
        if let shown = games.first(where: { $0.id == id })?.switches { try PS5Output(project).apply(shown) }
    }
}
