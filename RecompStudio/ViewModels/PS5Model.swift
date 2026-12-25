import Foundation
import Observation
import RecompStudioCore

@MainActor @Observable
final class PS5Model {
    private(set) var overview: PS5Overview?
    /// Why the backend's status is not shown. Every area is missing then.
    private(set) var problem: AppError?
    /// Empty until the tools were looked at.
    private(set) var tools: [PS5ToolReport] = []
    private(set) var isCheckingTools = false
    @ObservationIgnored private var toolCheck: Task<Void, Never>?

    let setup: PS5SetupModel
    @ObservationIgnored private let settings: SettingsModel
    @ObservationIgnored private let logger: AppLogger

    init(environment: AppEnvironment, setup: PS5SetupModel) {
        settings = environment.settings
        self.setup = setup
        logger = environment.logger
    }

    var backend: URL? { settings.ps5BackendFolder ?? setup.backend }
    var hasChosenBackend: Bool { settings.ps5BackendFolder != nil }

    func reload() {
        problem = nil
        do {
            overview = try PS5Overview.load(backend: backend)
        } catch {
            overview = try? PS5Overview.load(backend: nil)
            let wrapped = AppError.wrap(error, title: "The PS5 areas could not be read", suggestion: "Install XRecomp360 again.")
            logger.warning("PS5", "\(wrapped.title). \(wrapped.explanation)")
            problem = wrapped
        }
    }

    var toolchain: URL? { settings.ps5ToolchainFolder ?? setup.kit?.toolchain }
    var hasChosenToolchain: Bool { settings.ps5ToolchainFolder != nil }

    /// Only the newest check may show its result.
    func checkTools() {
        toolCheck?.cancel()
        tools = []
        guard let toolchain else { isCheckingTools = false; return }
        isCheckingTools = true
        let check = PS5Toolchain(folder: toolchain, backend: backend)
        toolCheck = Task {
            let found = await check.report()
            guard !Task.isCancelled else { return }
            tools = found
            isCheckingTools = false
        }
    }

    func setToolchain(_ folder: URL?) {
        settings.setPS5ToolchainFolder(folder)
        checkTools()
    }

    func chooseToolchain() {
        Task {
            if let folder = await FilePicker.folder(title: "PS5 Build Tools", message: "Choose the folder with the PS5 build tools, such as ThirdParty/ps5-check. XRecomp360 runs its scripts to look at the tools and to build.", start: toolchain) { setToolchain(folder) }
        }
    }

    func setBackend(_ folder: URL?) {
        settings.setPS5BackendFolder(folder)
        reload()
        checkTools()
    }

    func chooseBackend() {
        Task {
            if let folder = await FilePicker.folder(title: "PS5 Backend", message: "Choose the folder that contains \(PS5Overview.fileName). The PS5 steps run the scripts in it.", start: backend) { setBackend(folder) }
        }
    }
}
