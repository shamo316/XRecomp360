import Foundation
import Observation
import XRecomp360Core

/// Sends one finished update to the PS5. The address is kept in the settings. A name and password are kept nowhere, only while the app is open.
@MainActor @Observable
final class SendUpdateModel {
    enum State: Equatable { case asking, sending(sent: Int, total: Int), failed(SendProblem), done(UpdateSender.Sent) }

    struct Update: Identifiable, Equatable {
        /// The project.
        var id: UUID
        var name: String, appID: String, folder: URL
    }

    /// What the sheet is open for.
    private(set) var update: Update?
    private(set) var state = State.asking
    var host = ""
    var port = ""
    var name = ""
    var password = ""
    /// The FTP program asked for them once.
    private(set) var asksForLogin = false

    @ObservationIgnored private let settings: SettingsModel
    @ObservationIgnored private let logger: AppLogger
    @ObservationIgnored private var task: Task<Void, Never>?

    init(settings: SettingsModel, logger: AppLogger) { (self.settings, self.logger) = (settings, logger) }

    var isSending: Bool { if case .sending = state { true } else { false } }
    private var address: ConsoleAddress? { Int(port.isEmpty ? "\(ConsoleAddress.standardPort)" : port).flatMap { ConsoleAddress(host, port: $0) } }
    var canSend: Bool { address != nil && !isSending && (!asksForLogin || ConsoleLogin(name: name, password: password) != nil) }

    /// With a known address it starts at once.
    func open(_ new: Update) {
        guard update == nil else { return }
        (update, state, host, port) = (new, .asking, settings.consoleHost, "\(settings.consolePort)")
        if canSend { send() }
    }

    func send() {
        guard let update, let address, canSend else { return }
        settings.setConsole(address)
        (host, port, state) = (address.host, "\(address.port)", .sending(sent: 0, total: 0))
        var sender = UpdateSender(address: address, login: asksForLogin ? ConsoleLogin(name: name, password: password) : nil, logger: logger)
        if !settings.consoleAnswered { sender.firstWait = UpdateSender.firstWaitForPerson }
        task = Task { [sender] in
            do {
                let sent = try await sender.send(update.folder, appID: update.appID) { sent, total in
                    Task { @MainActor in self.show(sent, total) }
                }
                settings.consoleAnswered = true
                state = .done(sent)
            } catch let problem as SendProblem {
                if problem == .wantsLogin { asksForLogin = true }
                if ![.noAnswer, .notAllowed, .nothingListening, .incomplete].contains(problem) { settings.consoleAnswered = true }
                state = .failed(problem)
            } catch { state = .asking }
        }
    }

    /// Reports can come late, after the end or in another order.
    private func show(_ sent: Int, _ total: Int) {
        if case .sending(let before, _) = state, sent >= before { state = .sending(sent: sent, total: total) }
    }

    func cancel() { task?.cancel() }

    func close() {
        guard !isSending else { return }
        update = nil
    }
}
