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

    /// `nil` for a project without a finished package.
    public init?(_ project: Project) {
        let output = PS5Output(project)
        guard project.origin == .created, let made = output.made else { return nil }
        (id, name, self.made, switches) = (project.id, output.title, made, output.switches)
        refusal = output.updateRefusal(project.gameSource)
        update = output.update
        number = update == nil ? nil : output.lastUpdate
    }
}

extension PS5Output {
    public var switches: PackageQueue.Switches {
        .init(holdsAt30: holdsAt30, showsPS5Buttons: showsPS5Buttons, sharpensPicture: sharpensPicture, smoothsEdges: smoothsEdges, pedals: pedals)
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
