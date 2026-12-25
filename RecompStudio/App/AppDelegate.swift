import AppKit

/// Asks before quitting while a tool runs, and stops the tool first. Otherwise its compilers would go on without the app.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var recompiler: RecompilerModel?
    weak var setup: PS5SetupModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let runs = recompiler?.isBusy == true, setsUp = setup?.isRunning == true
        guard runs || setsUp else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = setsUp ? "The PS5 build tools are being set up" : "A tool is still running"
        alert.informativeText = setsUp ? "Quitting stops it. The next time, the setup goes on at the step where it was." : "Quitting stops it. The run is recorded as cancelled."
        alert.addButton(withTitle: "Stop and Quit")
        alert.addButton(withTitle: "Keep Running")
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        Task {
            await recompiler?.stop()
            await setup?.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
