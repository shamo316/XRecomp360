import Foundation

/// A finished game on the Game Updates page.
public struct UpdatableGame: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let name: String
    public let made: GameVersion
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
    public init?(_ project: Project) {
        let output = PS5Output(project)
        guard project.origin == .created, let made = output.made else { return nil }
        (id, name, self.made, switches) = (project.id, output.title, made, output.switches)
        refusal = output.updateRefusal(project.gameSource)
        update = output.update
        number = update == nil ? nil : output.lastUpdate
        updateSwitches = output.updateSwitches
    }
}

extension PS5Output {
    public var switches: PackageQueue.Switches { Self.switches(settingValues) }
    /// `nil` without a finished update.
    var updateSwitches: PackageQueue.Switches? {
        guard let update, let lastUpdate else { return nil }
        return Self.switches(Self.values(in: update.appending(path: "\(appID)/update-\(lastUpdate)/settings.txt")))
    }
    private static func switches(_ values: [String: String]) -> PackageQueue.Switches {
        .init(holdsAt30: values["hold_at_30"] == "1", showsPS5Buttons: values[buttonsKey] != "false", sharpensPicture: values[sharpKey] == "true",
              smoothsEdges: ["fxaa", "fxaa_extreme"].contains(values[edgesKey]), pedals: RacingPedals(setting: values[pedalsKey]))
    }

    /// Writes only what changed.
    public func apply(_ new: PackageQueue.Switches) throws {
        if holdsAt30 != new.holdsAt30 { try setHoldsAt30(new.holdsAt30) }
        if showsPS5Buttons != new.showsPS5Buttons { try setShowsPS5Buttons(new.showsPS5Buttons) }
        if sharpensPicture != new.sharpensPicture { try setSharpensPicture(new.sharpensPicture) }
        if smoothsEdges != new.smoothsEdges { try setSmoothsEdges(new.smoothsEdges) }
        if pedals != new.pedals { try setPedals(new.pedals) }
    }
}
