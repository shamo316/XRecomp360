import Foundation
import Observation
import RecompStudioCore
import Sparkle

/// Looks for new versions of the app and installs one when the person says so. Sparkle does the work, and the banner in the main window shows it.
@MainActor @Observable
final class UpdateModel: NSObject {
    enum State: Equatable {
        case idle, checking, available
        /// The part that is there, from 0 to 1. `nil` while the size is unknown.
        case downloading(Double?)
        case unpacking
        /// Ready, but the app is in use. It restarts when `isFree` says so.
        case waiting
        case installing, upToDate
        case failed(String)
    }

    private(set) var state = State.idle
    private(set) var version = ""
    /// What is new, as the version list has it. Empty when it says nothing.
    private(set) var notes = ""
    /// Set when the new version cannot be installed from here and has a page instead.
    private(set) var page: URL?
    private(set) var lastCheck: Date?
    /// False in a copy without a public key, and in tests.
    private(set) var isOn = false

    var checksAutomatically = false {
        didSet {
            guard isOn, checksAutomatically != oldValue else { return }
            updater?.automaticallyChecksForUpdates = checksAutomatically
            logger.info("Updates", checksAutomatically ? "The app looks for updates by itself." : "The app looks for updates only when asked.")
        }
    }

    /// False while a restart would stop a tool or lose what was typed.
    @ObservationIgnored var isFree: () -> Bool = { true }
    @ObservationIgnored private let logger: AppLogger
    @ObservationIgnored private var updater: SPUUpdater?
    @ObservationIgnored private var reply: ((SPUUserUpdateChoice) -> Void)?
    /// True when Sparkle would restart the app at once, because this update was made ready before.
    @ObservationIgnored private var isReady = false
    @ObservationIgnored private var cancelDownload: (() -> Void)?
    @ObservationIgnored private var expected: UInt64 = 0
    @ObservationIgnored private var received: UInt64 = 0

    init(logger: AppLogger) {
        self.logger = logger
    }

    /// False while an update is on its way, or its banner waits for an answer.
    var canCheck: Bool {
        switch state {
        case .idle, .upToDate, .failed: isOn
        default: false
        }
    }

    /// Starts the updater and looks for a new version. Without a connection nothing is shown.
    func start() {
        let environment = ProcessInfo.processInfo.environment
        let isTest = environment["RECOMPSTUDIO_DATA_ROOT"]?.isEmpty == false && environment["RECOMPSTUDIO_UPDATES"] != "1"
        guard updater == nil, !isTest, let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String, !key.isEmpty else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        do {
            try updater.start()
        } catch {
            logger.error("Updates", "The updater could not start. \(error.localizedDescription)")
            return
        }
        self.updater = updater
        checksAutomatically = updater.automaticallyChecksForUpdates
        lastCheck = updater.lastUpdateCheckDate
        isOn = true
        if checksAutomatically { updater.checkForUpdatesInBackground() }
    }

    func check() {
        guard canCheck else { return }
        updater?.checkForUpdates()
    }

    /// The button Update and Restart.
    func install() {
        guard state == .available, page == nil else { return }
        logger.info("Updates", "Updating to \(version).")
        if isReady { restartWhenFree() } else { answer(.install) }
    }

    /// Hides the banner until the next check.
    func close() {
        switch state {
        case .available:
            state = .idle
            answer(.dismiss)
        case .downloading:
            state = .idle
            cancelDownload?()
            cancelDownload = nil
        case .upToDate, .failed: state = .idle
        default: break
        }
    }

    private func answer(_ choice: SPUUserUpdateChoice) {
        let reply = reply
        self.reply = nil
        reply?(choice)
    }

    private func restartWhenFree() {
        state = .waiting
        Task {
            if !isFree() { logger.info("Updates", "The update is ready and waits until the app is free.") }
            while !isFree() { try? await Task.sleep(for: .seconds(1)) }
            guard state == .waiting else { return }
            state = .installing
            answer(.install)
        }
    }
}

extension UpdateModel: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        lastCheck = updater.lastUpdateCheckDate
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        let error = error as NSError
        guard error.domain != SUSparkleErrorDomain || error.code != Int(SUError.noUpdateError.rawValue) else { return }
        let cause = (error.userInfo[NSUnderlyingErrorKey] as? NSError).map { " \($0.localizedDescription)" } ?? ""
        logger.info("Updates", "\(error.localizedDescription)\(cause)")
    }
}

extension UpdateModel: SPUUserDriver {
    /// Never asked, because Info.plist answers it.
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        state = .checking
    }

    func showUpdateFound(with item: SUAppcastItem, state found: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        version = item.displayVersionString
        notes = item.itemDescriptionFormat == "html" ? "" : (item.itemDescription ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        page = item.isInformationOnlyUpdate ? item.infoURL : nil
        isReady = found.stage == .installing
        self.reply = reply
        state = .available
        logger.info("Updates", "XRecomp360 \(version) is available.")
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        let reason = ((error as NSError).userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber)?.int32Value
        // A newer version can exist that this Mac cannot run.
        let fits = reason != SPUNoUpdateFoundReason.systemIsTooOld.rawValue
        state = fits ? .upToDate : .failed("There is a new version, but it needs a newer macOS.")
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        let error = error as NSError
        let forged = [SUError.signatureError, .validationError].map { Int($0.rawValue) }
        let places = [SUError.runningFromDiskImageError, .runningTranslocated].map { Int($0.rawValue) }
        if error.domain == SUSparkleErrorDomain, places.contains(error.code) {
            state = .failed("Drag XRecomp360 to the Applications folder and open it there. Then it can update itself.")
        } else if error.domain == SUSparkleErrorDomain, forged.contains(error.code) {
            state = .failed("The update does not come from the makers of XRecomp360 or was damaged, so it was not used. Try again later.")
        } else if state == .checking {
            state = .failed("The app could not look for updates. Check your internet connection, or try again later.")
        } else {
            state = .failed("The update was not installed. \(error.localizedDescription)")
        }
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        cancelDownload = cancellation
        (expected, received) = (0, 0)
        state = .downloading(nil)
    }

    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
        expected = length
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += length
        guard case .downloading = state, expected > 0 else { return }
        state = .downloading(min(1, Double(received) / Double(expected)))
    }

    func showDownloadDidStartExtractingUpdate() {
        cancelDownload = nil
        state = .unpacking
    }

    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        self.reply = reply
        restartWhenFree()
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        state = .installing
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        reply = nil
        cancelDownload = nil
        switch state {
        case .upToDate, .failed: break
        default: state = .idle
        }
    }
}
