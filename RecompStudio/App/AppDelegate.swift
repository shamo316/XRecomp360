import AppKit

/// Asks before quitting while a tool runs, and stops the tool first. Otherwise its compilers would go on without the app.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var recompiler: RecompilerModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let recompiler, recompiler.isBusy else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "A tool is still running"
        alert.informativeText = "Quitting stops it. The run is recorded as cancelled."
        alert.addButton(withTitle: "Stop and Quit")
        alert.addButton(withTitle: "Keep Running")
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        Task {
            await recompiler.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
