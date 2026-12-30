/// The sidebar. The app opens on the first one, which needs none of the others.
enum AppSection: String, CaseIterable, Identifiable {
    case makePackage, queue, gameUpdates, dashboard, projects, gameAnalyzer, recompiler, compatibility, runtime, ps5Builder, logs, settings

    var id: String { rawValue }

    /// The pages that do the same work one step at a time.
    static let stepByStep: [AppSection] = [.dashboard, .projects, .gameAnalyzer, .recompiler, .compatibility, .runtime, .ps5Builder]

    /// The pages that are about one game, which is chosen at their top.
    var showsGame: Bool {
        switch self {
        case .dashboard, .gameAnalyzer, .recompiler, .compatibility, .ps5Builder: true
        case .makePackage, .queue, .gameUpdates, .projects, .runtime, .logs, .settings: false
        }
    }

    var title: String {
        switch self {
        case .makePackage: "Make .pkg"
        case .queue: "Queue"
        case .gameUpdates: "Game Updates"
        case .dashboard: "Dashboard"
        case .projects: "Projects"
        case .gameAnalyzer: "Game Analyzer"
        case .recompiler: "Recompiler"
        case .compatibility: "Compatibility"
        case .runtime: "Runtime"
        case .ps5Builder: "PS5 Builder"
        case .logs: "Logs"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .makePackage: "wand.and.stars"
        case .queue: "list.bullet.rectangle"
        case .gameUpdates: "arrow.up.circle"
        case .dashboard: "gauge.with.dots.needle.33percent"
        case .projects: "folder"
        case .gameAnalyzer: "doc.text.magnifyingglass"
        case .recompiler: "cpu"
        case .compatibility: "checklist"
        case .runtime: "play.rectangle"
        case .ps5Builder: "shippingbox"
        case .logs: "text.alignleft"
        case .settings: "gearshape"
        }
    }

    /// Set for a section that does not work yet.
    var plan: SectionPlan? {
        switch self {
        case .runtime:
            SectionPlan(phase: "a later phase", summary: "Will start a built game on this Mac and keep its log.", items: [
                "Starting and stopping the program that Recompiler built",
                "Its output, speed and crashes",
            ], note: "This is only about Mac programs, which can be started outside the app until then. Games for the PS5 come from the Make .pkg page.")
        case .makePackage, .queue, .gameUpdates, .dashboard, .projects, .gameAnalyzer, .recompiler, .compatibility, .ps5Builder, .logs, .settings:
            nil
        }
    }
}

struct SectionPlan {
    let phase: String
    let summary: String
    let items: [String]
    let note: String
}
