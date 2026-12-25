import AppKit
import RecompStudioCore

/// Asks what to do about a disc that a game says it has and that was not chosen.
@MainActor
enum DiscQuestion {
    enum Answer { case choose, goOn, leaveOut }

    static func ask(_ name: String, _ discs: [GameDisc], missing: Int, problem: String?) -> Answer {
        let count = discs[0].count, have = discs.map(\.number).sorted().map(String.init).joined(separator: " and ")
        let chosen = discs.count == 1 ? "“\(name)” is disc \(have) of \(count)." : "You have chosen discs \(have) of “\(name)”."
        let alert = NSAlert()
        alert.messageText = "This game has \(count) discs, and disc \(missing) is missing"
        alert.informativeText = (problem.map { $0 + "\n\n" } ?? "")
            + "\(chosen) With all discs in one .pkg, the game changes discs by itself. Without disc \(missing), it stops when it asks for that disc, and some games do not start at all."
        alert.addButton(withTitle: "Choose Disc \(missing)…")
        alert.addButton(withTitle: "Go On Without It")
        alert.addButton(withTitle: "Leave This Game Out")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .choose
        case .alertSecondButtonReturn: return .goOn
        default: return .leaveOut
        }
    }
}
