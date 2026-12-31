import Foundation

/// A finished game on the Game Updates page.
public struct UpdatableGame: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let name: String
    public let made: GameVersion
    /// When the last whole package was finished. An update does not change it. `nil` when nothing tells.
    public let finished: Date?
    public var switches: PackageQueue.Switches
    /// Why no update can be made now.
    public let refusal: UpdateRefusal?
    /// The number and the folder of the last update for the last package.
    public let number: Int?
    public let update: URL?
    /// The switches in that update.
    let updateSwitches: PackageQueue.Switches?
    /// Whether the update would bring other switches to the console than the page shows.
    public var updateIsBehind: Bool { updateSwitches.map { $0 != switches } ?? false }

    /// `nil` for a project without a finished package.
    public init?(_ project: Project, finished: Date? = nil) {
        let output = PS5Output(project)
        guard project.origin == .created, let made = output.made else { return nil }
        (id, name, self.made, switches) = (project.id, output.title, made, output.switches)
        self.finished = finished
        refusal = output.updateRefusal(project.gameSource)
        update = output.update
        number = update == nil ? nil : output.lastUpdate
        updateSwitches = output.updateSwitches
    }

    /// The last finished game first. Those without a date come last, and equal ones go by their name.
    public static func isBefore(_ one: Self, _ other: Self) -> Bool {
        if one.finished != other.finished { return (one.finished ?? .distantPast) > (other.finished ?? .distantPast) }
        let names = one.name.localizedStandardCompare(other.name)
        return names == .orderedSame ? one.id.uuidString < other.id.uuidString : names == .orderedAscending
    }
}

extension ProjectStoring {
    /// From the project's own history, which moves with its folder and stays after Clean Up. Without an entry there, the date of the file.
    public func packageFinished(_ project: Project) async -> Date? {
        if let run = try? await runs(for: project.id, limit: 1_000).first(where: { $0.kind == .ps5Package && $0.outcome == .succeeded }) { return run.endedAt ?? run.startedAt }
        return PS5Output(project).package.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
    }
}

extension PS5Output {
    public var switches: PackageQueue.Switches { Self.switches(settingValues, namesPicture: namesPicture) }
    /// `nil` without a finished update.
    var updateSwitches: PackageQueue.Switches? {
        guard let update, let lastUpdate else { return nil }
        return Self.switches(Self.values(in: update.appending(path: "\(appID)/update-\(lastUpdate)/settings.txt")), namesPicture: namesPicture)
    }
    private static func switches(_ values: [String: String], namesPicture: Bool) -> PackageQueue.Switches {
        .init(holdsAt30: values["hold_at_30"] == "1", showsPS5Buttons: values[buttonsKey] != "false", sharpensPicture: values[sharpKey] == "true",
              smoothsEdges: ["fxaa", "fxaa_extreme"].contains(values[edgesKey]), namesPicture: namesPicture)
    }

    /// Writes only what changed.
    public func apply(_ new: PackageQueue.Switches) throws {
        if holdsAt30 != new.holdsAt30 { try setHoldsAt30(new.holdsAt30) }
        if showsPS5Buttons != new.showsPS5Buttons { try setShowsPS5Buttons(new.showsPS5Buttons) }
        if sharpensPicture != new.sharpensPicture { try setSharpensPicture(new.sharpensPicture) }
        if smoothsEdges != new.smoothsEdges { try setSmoothsEdges(new.smoothsEdges) }
        if namesPicture != new.namesPicture { try setNamesPicture(new.namesPicture) }
    }
}
