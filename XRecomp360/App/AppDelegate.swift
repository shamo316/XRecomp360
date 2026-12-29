import AppKit

/// Asks before quitting while a tool runs, and stops the tool first. Otherwise its compilers would go on without the app.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let runs = model?.recompiler.isBusy == true, setsUp = model?.ps5.setup.isRunning == true, waiting = model?.queue.queue.next.count ?? 0
        guard runs || setsUp else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = setsUp ? "The PS5 build tools are being set up" : "A tool is still running"
        alert.informativeText = setsUp ? "Quitting stops it. The next time, the setup goes on at the step where it was." : "Quitting stops it. The run is recorded as cancelled." + (waiting > 0 || model?.queue.queue.running != nil ? " The queue is kept. Continue on the Queue page goes on with it the next time." : "")
        alert.addButton(withTitle: "Stop and Quit")
        alert.addButton(withTitle: "Keep Running")
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        Task {
            await model?.stopWork()
            await model?.ps5.setup.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
