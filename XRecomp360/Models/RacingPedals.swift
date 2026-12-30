import Foundation

/// How strongly the triggers of a DualSense push back in a racing game, each from 0, which leaves the effect out, to 8.
/// The PS5 program reads it from the line `triggers=pedals.2.1.3` in `settings.txt`: `xrecomp360-ps5-runtime/rexglue/app/trigger_feel.h`.
public struct RacingPedals: Codable, Sendable, Equatable {
    public static let strengths = 0...8
    /// L2, R2, and both for a moment when the game's vibration jumps.
    public var brake: Int, throttle: Int, buzz: Int

    public init(brake: Int = 2, throttle: Int = 1, buzz: Int = 3) { (self.brake, self.throttle, self.buzz) = (brake, throttle, buzz) }

    /// `nil` for everything that the program takes as off.
    init?(setting: String?) {
        guard let parts = setting?.wholeMatch(of: /pedals\.([0-8])\.([0-8])\.([0-8])/)?.output, let brake = Int(parts.1), let throttle = Int(parts.2), let buzz = Int(parts.3) else { return nil }
        self.init(brake: brake, throttle: throttle, buzz: buzz)
    }

    var setting: String {
        let numbers = [brake, throttle, buzz].map { String(min(max($0, Self.strengths.lowerBound), Self.strengths.upperBound)) }
        return "pedals." + numbers.joined(separator: ".")
    }
}
