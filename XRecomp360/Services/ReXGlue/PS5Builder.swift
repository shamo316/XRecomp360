import CoreGraphics
import Foundation
import ImageIO

/// Where the PS5 version of a project is kept, and what of it is there.
public struct PS5Output: Sendable, Equatable {
    /// `ps5` in the ReXGlue project.
    public let root: URL
    public let appID: String
    public let title: String

    public init(_ project: Project) {
        root = project.rexFolder.appending(path: "ps5", directoryHint: .isDirectory)
        appID = project.ps5AppID ?? Self.standardAppID(project.id)
        title = project.ps5Title ?? project.displayName
    }

    /// The app as a folder: the program, the console's files about it, and the game.
    public var app: URL { root.appending(path: appID, directoryHint: .isDirectory) }
    public var game: URL { app.appending(path: "game", directoryHint: .isDirectory) }

    /// The discs of the game, when it has several. The Make .pkg page writes them. The first is the game source of the project.
    var discList: URL { root.appending(path: "discs.json") }
    public var discs: [GameDisc] { (try? JSONDecoder().decode([GameDisc].self, from: Data(contentsOf: discList))) ?? [] }

    public func setDiscs(_ discs: [GameDisc]) throws {
        let files = FileManager.default
        guard discs.count > 1 else {
            if files.fileExists(atPath: discList.path) { try files.removeItem(at: discList) }
            return
        }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(discs).write(to: discList, options: .atomic)
    }

    /// The add-ons that go into the package. The program looks for them in `addons`, next to `game`.
    var addOnList: URL { root.appending(path: "addons.json") }
    public var addOns: [GameAddOn] { (try? JSONDecoder().decode([GameAddOn].self, from: Data(contentsOf: addOnList))) ?? [] }
    var addOnFolder: URL { app.appending(path: "addons", directoryHint: .isDirectory) }

    public func setAddOns(_ addOns: [GameAddOn]) throws {
        let files = FileManager.default
        guard !addOns.isEmpty else {
            if files.fileExists(atPath: addOnList.path) { try files.removeItem(at: addOnList) }
            return
        }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(addOns).write(to: addOnList, options: .atomic)
    }

    /// The add-ons as they are now. A package is never made without one that somebody chose, because a save can need it.
    func checkedAddOns(titleID: String?) throws -> [GameAddOn] {
        try addOns.map { old in
            guard FileManager.default.fileExists(atPath: old.url.path), let now = try AddOnReader.read(old.url) else {
                throw AppError(title: "The add-on “\(old.name)” is missing", explanation: "It is no longer at \(old.url.path).", suggestion: "Connect the disk with it, or choose the game again and remove the add-on from it.")
            }
            if let titleID, now.titleID != titleID {
                throw AppError(title: "“\(now.name)” belongs to another game", explanation: "It is for the title \(now.titleID), and this game is \(titleID).", suggestion: "Choose the game again and remove the add-on from it.")
            }
            return now
        }
    }

    /// Copies the add-ons next to the game. The copies are only there while a package is made.
    func placeAddOns(_ addOns: [GameAddOn]) throws {
        try removeAddOnCopies()
        guard !addOns.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(at: addOnFolder, withIntermediateDirectories: false)
            // On the same disk macOS lets a copy share its data with the original.
            for addOn in addOns { try FileManager.default.copyItem(at: addOn.url.resolvingSymlinksInPath(), to: addOnFolder.appending(path: addOn.fileName)) }
        } catch {
            try? removeAddOnCopies()
            throw AppError.wrap(error, title: "The add-ons could not be copied", suggestion: "Check that the disk with them is connected.")
        }
    }

    func removeAddOnCopies() throws {
        if FileManager.default.fileExists(atPath: addOnFolder.path) { try FileManager.default.removeItem(at: addOnFolder) }
    }

    /// The PS5 program looks for disc 2 in `disc2`, next to `game`. That holds the disc the game starts from.
    func folder(_ disc: GameDisc) -> URL { app.appending(path: "disc\(disc.number)", directoryHint: .isDirectory) }

    /// Every source to unpack, and the folder for it.
    func parts(_ source: GameSource) throws -> [(source: GameSource, folder: URL)] {
        let main = PathValidator.canonicalPath(source.url), discs = discs
        // The list belongs to another source when the person chose a new one on the Dashboard.
        guard let first = discs.first, PathValidator.canonicalPath(first.url) == main else { return [(source, game)] }
        return try [(source, game)] + discs.dropFirst().map { (try GameSourceDetector.detect($0.url), folder($0)) }
    }

    /// The file that a folder was unpacked from, to notice another one in its place that is older than the unpacked files.
    struct File: Codable, Equatable {
        var byteCount: Int
        var modifiedAt: Date

        init?(_ url: URL) {
            guard let values = try? URL(filePath: url.path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]), let size = values.fileSize, let date = values.contentModificationDate else { return nil }
            (byteCount, modifiedAt) = (size, date)
        }
    }
    private var unpackedList: URL { root.appending(path: "unpacked.json") }
    private var unpacked: [String: File] { (try? JSONDecoder().decode([String: File].self, from: Data(contentsOf: unpackedList))) ?? [:] }

    func setUnpacked(_ file: File?, for folder: URL) {
        var all = unpacked
        all[folder.lastPathComponent] = file
        try? JSONEncoder().encode(all).write(to: unpackedList, options: .atomic)
    }

    /// True for a folder from before version 0.5.6, which has no entry.
    func isSameFile(_ url: URL, for folder: URL) -> Bool {
        guard let before = unpacked[folder.lastPathComponent] else { return true }
        guard let now = File(url) else { return false }
        return now.byteCount == before.byteCount && abs(now.modifiedAt.timeIntervalSince(before.modifiedAt)) < 0.01
    }

    /// The version of the last finished package, and which version of the app built the program of each app id.
    private struct Versions: Codable {
        var made: GameVersion?
        var programs: [String: String] = [:]
        /// For small updates, by app id: the program that was built, the one in the last finished package, and the number of the last update.
        var built: [String: StartProgram]?
        var packed: [String: StartProgram]?
        var contents: [String: PackageContents]?
        var updates: [String: Int]?
        /// `nil` is off. Not in `settings.txt`, because the program on the console has no use for it.
        var namesPicture: Bool?
    }
    private var versionList: URL { root.appending(path: "versions.json") }
    private var versions: Versions { (try? JSONDecoder().decode(Versions.self, from: Data(contentsOf: versionList))) ?? Versions() }
    private func change(_ edit: (inout Versions) -> Void) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var all = versions
        edit(&all)
        try JSONEncoder().encode(all).write(to: versionList, options: .atomic)
    }

    /// `nil` when no package was made yet.
    public var made: GameVersion? { versions.made ?? (package == nil ? nil : .uncounted) }
    var lastNumber: String? { versions.made?.number }
    func setMade(_ version: GameVersion) throws { try change { $0.made = version } }
    /// A step alone can pack a program that an earlier version of the app built, and the game is then still that of the earlier one.
    var programVersion: String? { versions.programs[appID] }
    func setProgramVersion(_ app: String) throws { try change { $0.programs[appID] = app } }

    /// Whether the app writes the game's name on the game's own picture. A picture that the person chose never gets it.
    public var namesPicture: Bool { versions.namesPicture ?? false }
    public func setNamesPicture(_ on: Bool) throws { try change { $0.namesPicture = on ? true : nil } }

    var built: StartProgram? { versions.built?[appID] }
    /// `nil` when the last package was made before the program looked for updates.
    var packed: StartProgram? { versions.packed?[appID] }
    /// The number of the last update that fits the last package. `nil` when there is none.
    public var lastUpdate: Int? { versions.updates?[appID].flatMap { number in packed.map { number > $0.number } == true ? number : nil } }
    var packedContents: PackageContents? { versions.contents?[appID] }
    func setBuilt(_ program: StartProgram) throws { try change { $0.built = ($0.built ?? [:]).merging([appID: program]) { $1 } } }
    func setPacked(_ contents: PackageContents) throws {
        let program = built
        try change {
            $0.packed = $0.packed ?? [:]
            $0.contents = $0.contents ?? [:]
            $0.packed?[appID] = program
            $0.contents?[appID] = contents
        }
    }
    func setUpdate(_ number: Int) throws { try change { $0.updates = ($0.updates ?? [:]).merging([appID: number]) { $1 } } }

    /// Holds one folder, named after the game, with what goes to the console.
    public var updates: URL { root.appending(path: "update", directoryHint: .isDirectory) }
    /// The finished update with the folder of the app id in it.
    public var update: URL? {
        guard lastUpdate != nil else { return nil }
        let found = ((try? FileManager.default.contentsOfDirectory(at: updates, includingPropertiesForKeys: nil)) ?? []).filter { !$0.lastPathComponent.hasPrefix(".") }
        return found.first { FileManager.default.fileExists(atPath: $0.appending(path: "\(appID)/info.bin").path) }
    }

    /// Folders of discs that are no longer part of the game.
    func oldDiscs(_ parts: [(source: GameSource, folder: URL)]) -> [URL] {
        let wanted = Set(parts.map(\.folder.lastPathComponent))
        return ((try? FileManager.default.contentsOfDirectory(at: app, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.wholeMatch(of: /disc[0-9]+/) != nil && !wanted.contains($0.lastPathComponent) }
    }
    public var program: URL { app.appending(path: "eboot.bin") }
    public var packages: URL { root.appending(path: "pkg", directoryHint: .isDirectory) }
    /// The icon the person chose, already in the console's size.
    public var icon: URL { root.appending(path: "icon0.png") }

    /// Read by the PS5 program when the game starts. Its place here keeps it when the program is built again.
    var settings: URL { root.appending(path: "settings.txt") }
    /// For a game whose speed follows its pictures: it gets at most 30 of them a second.
    public var holdsAt30: Bool { switches.holdsAt30 }
    /// The program shows PS5 buttons in place of A, B, X and Y unless this is off.
    public var showsPS5Buttons: Bool { switches.showsPS5Buttons }
    static let buttonsKey = "gpu.xenos.ps5_button_icons"
    /// The picture is enlarged for the screen along its edges, and textures stay sharp at a flat angle.
    public var sharpensPicture: Bool { switches.sharpensPicture }
    static let sharpKey = "gpu.xenos.present_sharp", filterKey = "gpu.anisotropic_override"
    public var smoothsEdges: Bool { switches.smoothsEdges }
    static let edgesKey = "gpu.xenos.swap_post_effect"
    /// The lines of `settings.txt`: the limit, settings of ReXGlue, and in older projects the triggers of the DualSense. The app never changes that line.
    var settingValues: [String: String] { Self.values(in: settings) }
    static func values(in file: URL) -> [String: String] {
        let lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline).map { $0.split(separator: "=", maxSplits: 1).map(String.init) }
        return Dictionary(lines.filter { $0.count == 2 }.map { ($0[0], $0[1]) }) { $1 }
    }

    /// An estimate of the free space the console needs to install a package. The author of another packaging tool measured it, XRecomp360 has not checked it.
    public static func spaceToInstall(_ package: Int64) -> Int64 { package + package / 5 + 2_000_000_000 }

    public var hasGame: Bool { Self.executable(in: game) != nil }
    public var hasProgram: Bool { FileManager.default.fileExists(atPath: program.path) }
    public var hasIcon: Bool { FileManager.default.fileExists(atPath: icon.path) }
    /// The finished package. One from before the name was changed counts too, and so does one with the name the packer gives.
    public var package: URL? {
        let found = ownPackages
        return found.first { $0.lastPathComponent == packageName } ?? found.first
    }

    /// `[Game name]-[X360]-[PPSA90123].pkg`. Only the file has this name. The console knows the package by the content id inside, which stays as it is.
    public var packageName: String { "[\(Self.fileName(title))]\(packageEnding)" }
    private var packageEnding: String { "-[X360]-[\(appID)].pkg" }

    private var ownPackages: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: packages, includingPropertiesForKeys: nil)) ?? [])
            .filter { isFromPacker($0) || $0.lastPathComponent.hasPrefix("[") && $0.lastPathComponent.hasSuffix(packageEnding) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    /// The packer names its file after the content id, such as `UP9000-PPSA90123_00-RECOMPFORGE00002-A0100-V0100.pkg`.
    private func isFromPacker(_ file: URL) -> Bool { file.pathExtension == "pkg" && file.lastPathComponent.hasPrefix("UP9000-\(appID)_") }

    /// Gives the package that was just made its name. It takes the place of an older one of this app id, also when the game had another name then.
    func namePackage() throws -> URL? {
        let own = ownPackages
        guard let made = own.first(where: isFromPacker) else { return nil }
        for old in own where old != made { try FileManager.default.removeItem(at: old) }
        let named = packages.appending(path: packageName)
        try FileManager.default.moveItem(at: made, to: named)
        return named
    }

    /// A name that macOS and the FAT and exFAT drives for the console accept. Square brackets become round ones, because they frame the parts of the file name.
    static func fileName(_ title: String) -> String {
        var text = title.precomposedStringWithCanonicalMapping.replacing(/\s*:\s+/, with: " - ").replacing(/[\/\\:|]/, with: "-").replacing(/[?*"<>]/, with: "")
        text = text.replacing("[", with: "(").replacing("]", with: ")")
        text = String(String.UnicodeScalarView(text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : $0 }))
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // A file name can have 255 bytes. This leaves room for the rest, and for programs that add to it.
        while text.utf8.count > 150 { text.removeLast() }
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? "Game" : text
    }

    /// The same project always gets the same id, because the console keeps saves by it. The range was picked to stay away from
    /// the ids of games in shops, and from those of the test programs in the PS5 runtime.
    static func standardAppID(_ project: UUID) -> String {
        let number = withUnsafeBytes(of: project.uuid) { $0.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 } }
        return "PPSA\(90_000 + number % 9_000)"
    }

    public static func isAppID(_ text: String) -> Bool { text.wholeMatch(of: /PPSA[0-9]{5}/) != nil }

    /// A disc can write the name as Default.xex.
    static func executable(in game: URL) -> URL? {
        (try? FileManager.default.contentsOfDirectory(atPath: game.path))?.first { $0.lowercased() == "default.xex" }.map { game.appending(path: $0) }
    }
}

/// The programs and scripts of the PS5 steps. They are in folders of their own, and the app runs them as separate programs.
public struct PS5Kit: Sendable {
    /// The folder with `ps5-status.json`.
    public let backend: URL
    /// The folder with `vm.sh`.
    public let toolchain: URL
    /// The version of this app. It is written into game.log, so that a log tells which app made the program, and gives the package its number.
    var appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"

    public init(backend: URL, toolchain: URL) {
        self.backend = backend
        self.toolchain = toolchain
    }

    var buildScript: URL { backend.appending(path: "rexglue/build-game.sh") }
    var packageScript: URL { backend.appending(path: "make-pkg.sh") }
    var updateScript: URL { backend.appending(path: "make-update.sh") }
    var startScript: URL { toolchain.appending(path: "start.sh") }
    /// Next to the build tools.
    static func packageTools(_ toolchain: URL) -> URL { toolchain.deletingLastPathComponent().appending(path: "pkg-tools", directoryHint: .isDirectory) }

    func environment(_ finder: ToolFinder) -> [String: String] {
        finder.environment.merging(["PS5_CHECK": toolchain.path, "PKG_TOOLS": Self.packageTools(toolchain).path, "APP_VERSION": appVersion]) { $1 }
    }

    /// All scripts are there. It says nothing about the tools in Linux.
    public var isComplete: Bool { (try? requireAll()) != nil }

    /// False when the setup did not get the converter for small updates. A package never needs it. Tools that were not set up by the app say so themselves.
    public var makesUpdates: Bool {
        guard let data = try? Data(contentsOf: toolchain.deletingLastPathComponent().appending(path: "setup.json")), let done = try? JSONDecoder().decode([String: String].self, from: data) else { return true }
        return done[PS5SetupStep.converter.rawValue] == PS5SetupCatalog.converterStamp
    }

    func requireAll() throws { try require([buildScript, packageScript, startScript, toolchain.appending(path: "vm.sh")]) }

    /// The folders in a copy of XRecomp360's own source folder that holds `start`, such as the one the app was built in.
    public static func near(_ start: URL) -> PS5Kit? {
        var folder = start.standardizedFileURL
        while folder.path != "/" {
            folder.deleteLastPathComponent()
            let kit = PS5Kit(backend: folder.appending(path: "xrecomp360-ps5-runtime", directoryHint: .isDirectory), toolchain: folder.appending(path: "ThirdParty/ps5-check", directoryHint: .isDirectory))
            if kit.isComplete { return kit }
        }
        return nil
    }

    func require(_ files: [URL]) throws {
        guard let missing = files.first(where: { !FileManager.default.isExecutableFile(atPath: $0.path) }) else { return }
        throw AppError(title: "A part of the PS5 build tools is missing", explanation: "There is no program at \(missing.path).", suggestion: "See the list of build tools on the PS5 Builder page.")
    }

    /// All builds share one Linux system and its folders, so two at once would spoil each other. This also sees builds that XRecomp360 did not start.
    var isUsedByAnotherBuild: Bool {
        get async {
            // The scripts of the PS5 runtime put their input into a folder that ends in their process number, and remove it at the end.
            if inputs.contains(where: \.isInUse) { return true }
            guard await isLinuxRunning else { return false }
            // The brackets keep the search from finding itself.
            let inside = ToolCommand(toolchain.appending(path: "vm.sh"), ["pgrep", "-f", "[/]root/(ps5|radv)"], folder: toolchain, environment: ToolFinder().environment)
            return (try? await ProcessRunner.capture(inside))?.stdout.contains(where: \.isNumber) == true
        }
    }

    /// The input folders of builds, and whether the script that made each one still runs. After a crash macOS can have given its number to another program.
    private var inputs: [(folder: URL, isInUse: Bool)] {
        let shared = toolchain.appending(path: "shared", directoryHint: .isDirectory)
        return ((try? FileManager.default.contentsOfDirectory(at: shared, includingPropertiesForKeys: nil)) ?? []).compactMap { folder in
            guard let number = folder.lastPathComponent.firstMatch(of: /-(\d+)$/).flatMap({ pid_t($0.1) }) else { return nil }
            let created = (try? FileManager.default.attributesOfItem(atPath: folder.path))?[.creationDate] as? Date
            return (folder, ProcessIdentity.isRunning(number, since: created ?? .now))
        }
    }

    /// Removes what builds that were killed left in the shared folder. Each is as large as the code of a game.
    func removeOldInput() {
        for input in inputs where !input.isInUse && input.folder.lastPathComponent.wholeMatch(of: /ps5-(game|graphics|rexglue)-\d+/) != nil {
            try? FileManager.default.removeItem(at: input.folder)
        }
    }

    /// After a crash of the Mac, Lima finds the process number of the Linux system from before it. When another program has that number now, Lima
    /// refuses to start the system, and to stop it by force would end that program.
    func forgetEndedLinux() {
        for name in ["ha.pid", "vz.pid"] {
            let file = toolchain.appending(path: "home/ps5check/\(name)")
            guard let text = try? String(contentsOf: file, encoding: .utf8), let number = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let written = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date, !ProcessIdentity.isRunning(number, since: written) else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    private var startMark: URL { toolchain.appending(path: ".started-by-app") }
    /// When the Linux system that runs now was started. Lima writes the file then.
    private var linuxStart: String? {
        ((try? FileManager.default.attributesOfItem(atPath: toolchain.appending(path: "home/ps5check/ha.pid").path))?[.modificationDate] as? Date).map { "\($0.timeIntervalSince1970)" }
    }

    /// Notes that this app started the Linux system and will stop it.
    func markLinux() {
        guard let linuxStart else { return }
        try? Data("\(getpid()) \(linuxStart)".utf8).write(to: startMark, options: .atomic)
    }

    func forgetMark() { try? FileManager.default.removeItem(at: startMark) }

    /// True when the app started the Linux system that runs now, and ended without stopping it. One that somebody else started is not meant.
    var isLinuxLeftOn: Bool {
        get async {
            guard let parts = (try? String(contentsOf: startMark, encoding: .utf8))?.split(separator: " "), parts.count == 2, let app = pid_t(parts[0]),
                  let written = (try? FileManager.default.attributesOfItem(atPath: startMark.path))?[.modificationDate] as? Date, !ProcessIdentity.isRunning(app, since: written) else { return false }
            guard linuxStart == String(parts[1]), await isLinuxRunning else {
                forgetMark()
                return false
            }
            return true
        }
    }

    var isLinuxRunning: Bool {
        get async {
            forgetEndedLinux()
            var environment = ToolFinder().environment
            environment["LIMA_HOME"] = toolchain.appending(path: "home").path
            let command = ToolCommand(toolchain.appending(path: "lima/bin/limactl"), ["list", "ps5check", "--format", "{{.Status}}"], folder: toolchain, environment: environment)
            return (try? await ProcessRunner.capture(command))?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "Running"
        }
    }
}

/// The output of the PS5 scripts and of `rexglue vfs dump`.
public struct PS5OutputParser: OutputParser {
    public private(set) var activity: RunActivity?
    public private(set) var summary: String?
    public private(set) var lastLine: String?
    private var build = BuildOutputParser()

    public init(_ activity: String) { self.activity = RunActivity(activity) }

    public var diagnostics: [Diagnostic] { build.diagnostics }

    public mutating func read(_ line: OutputLine) {
        let text = line.text.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty { lastLine = text }
        build.read(line)
        if let step = build.activity, step.step != nil { activity = step }
        if text.hasPrefix("=== ") { activity = RunActivity(String(text.dropFirst(4))) }
        if let match = text.wholeMatch(of: /Bytes: +(\d+)/), let bytes = Int64(match.1) { summary = "\(bytes.formatted(.byteCount(style: .file))) unpacked" }
    }
}

/// The three steps from a recompiled project to a `.pkg`. Everything is written below `ps5` in the ReXGlue project. The game source is only read.
/// The result holds the game of the person who made it, and only a console that was opened for homebrew accepts it.
extension Recompiler {
    static let linuxDidNotStart = "The Linux build system did not start"

    /// Puts a copy of the game's files into the app folder. Each disc gets a folder of its own, and one that is already there stays.
    @discardableResult
    public func unpackForPS5(_ project: Project, sdk: SDKInstallation, onEvent: @escaping Handler) async throws -> ToolRun {
        try await exclusive(project) {
            try requireWritable(project)
            try requireGame(project)
            try await requireOneRelease(project)
            try await requireUnchangedSource(project)
            guard let source = project.gameSource else { throw CancellationError() }
            let output = PS5Output(project), files = FileManager.default, parts = try output.parts(source)
            for part in parts { try PathValidator.checkSeparate(output.root, role: "PS5 folder", from: part.source.url) }
            try createFolder(output.app)
            for old in output.oldDiscs(parts) { try files.removeItem(at: old) }
            var missing: [(source: GameSource, folder: URL)] = []
            for part in parts where try await !hasUnpacked(part, project, sdk: sdk) { missing.append(part) }
            // Someone who asks for this step alone wants the files again.
            if missing.isEmpty { missing = parts }
            try Self.requireSpace(missing.reduce(1 << 30) { $0 + Self.size($1.source.url) }, at: output.app)
            var last: ToolRun?
            for part in missing {
                let run = try await unpack(part, project, sdk: sdk, output: output, onEvent: onEvent)
                guard run.outcome == .succeeded else { return run }
                last = run
            }
            guard let last else { throw CancellationError() }
            return last
        }
    }

    private func unpack(_ part: (source: GameSource, folder: URL), _ project: Project, sdk: SDKInstallation, output: PS5Output, onEvent: @escaping Handler) async throws -> ToolRun {
        let files = FileManager.default, partial = Self.unfinished(part.folder)
        try? files.removeItem(at: partial)
        defer { try? files.removeItem(at: partial) }
        let command = unpackCommand(part, sdk: sdk, output: output), file = PS5Output.File(part.source.url)
        return try await run(.ps5Files, command, project: project, sdk: sdk, parser: PS5OutputParser("Reading \(part.source.url.lastPathComponent)"), onEvent: onEvent) { _, _, note in
            guard PS5Output.executable(in: partial) != nil else {
                throw AppError(title: "The game has no default.xex", explanation: "There is none at the top of \(part.source.url.path).", suggestion: "The PS5 program starts default.xex. Choose the folder or image that holds it.")
            }
            let update = partial.appending(path: "$SystemUpdate")
            if files.fileExists(atPath: update.path) {
                try files.removeItem(at: update)
                note("Left out $SystemUpdate, an update for the Xbox 360 that the game does not use.")
            }
            if files.fileExists(atPath: part.folder.path) {
                _ = try files.replaceItemAt(part.folder, withItemAt: partial)
            } else {
                try files.moveItem(at: partial, to: part.folder)
            }
            output.setUnpacked(file, for: part.folder)
        }
    }

    static func unfinished(_ folder: URL) -> URL {
        folder.deletingLastPathComponent().appending(path: ".\(folder.lastPathComponent)-unfinished", directoryHint: .isDirectory)
    }

    private func unpackCommand(_ part: (source: GameSource, folder: URL), sdk: SDKInstallation, output: PS5Output) -> ToolCommand {
        let partial = Self.unfinished(part.folder).path
        return part.source.kind == .folder
            // -c shares the data with the original where the disk can do that, so the copy takes no room.
            ? ToolCommand(URL(filePath: "/bin/cp"), ["-cR", part.source.url.path, partial], folder: output.app, environment: tools().environment)
            : ToolCommand(sdk.tool, ["vfs", "dump", part.source.url.path, partial], folder: output.app, environment: tools().environment)
    }

    /// True when the app folder holds the files of the game that the project uses now. A folder can change inside without a trace, so its copy is always made again.
    func hasUnpackedGame(_ project: Project, sdk: SDKInstallation) async throws -> Bool {
        guard let source = project.gameSource else { return false }
        let output = PS5Output(project), parts = try output.parts(source)
        for part in parts where try await !hasUnpacked(part, project, sdk: sdk) { return false }
        return output.oldDiscs(parts).isEmpty
    }

    private func hasUnpacked(_ part: (source: GameSource, folder: URL), _ project: Project, sdk: SDKInstallation) async throws -> Bool {
        let output = PS5Output(project), command = unpackCommand(part, sdk: sdk, output: output).display
        guard PS5Output.executable(in: part.folder) != nil, part.source.kind != .folder,
              let last = try await store.runs(for: project.id, limit: 1_000).first(where: { $0.kind == .ps5Files && $0.outcome == .succeeded && $0.command == command }),
              output.isSameFile(part.source.url, for: part.folder), let changed = try? part.source.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return false }
        return changed < last.startedAt
    }

    /// Stops the Linux system that this app left on when it crashed. It takes gigabytes of memory. A build that goes on in it may end first.
    public func stopLeftLinux(_ kit: PS5Kit) {
        guard cleaning == nil else { return }
        cleaning = Task {
            guard await kit.isLinuxLeftOn else { return }
            while await kit.isUsedByAnotherBuild {
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
            }
            guard !Task.isCancelled, await kit.isLinuxLeftOn else { return }
            let command = ToolCommand(kit.startScript, ["stop"], folder: kit.toolchain, environment: kit.environment(tools()))
            // The next build cancels this and then waits, and half a stop would be no help to it.
            _ = await Task { try? await ProcessRunner.capture(command) }.value
            kit.forgetMark()
        }
    }

    private func endCleaning() async {
        cleaning?.cancel()
        await cleaning?.value
    }

    /// Compiles the generated code with the PS5 version of ReXGlue. The Linux build system is started for it and stopped again when it was not running.
    /// With `isUpdate` only the program of a small update is made, next to the app folder, which stays as it is.
    @discardableResult
    public func buildForPS5(_ project: Project, sdk: SDKInstallation, kit: PS5Kit, isUpdate: Bool = false, onEvent: @escaping Handler) async throws -> ToolRun {
        try await exclusive(project) {
            try requireWritable(project)
            try await requireOneRelease(project)
            try kit.require([kit.buildScript, kit.startScript, kit.toolchain.appending(path: "vm.sh")])
            guard sdk.version == SDKCatalog.current.version else {
                throw AppError(title: "The PS5 version needs ReXGlue \(SDKCatalog.current.version)", explanation: "This project uses \(sdk.version), and its code does not fit the PS5 changes.", suggestion: "Use ReXGlue \(SDKCatalog.current.version) in this project and generate the code again.")
            }
            guard let codegen = try await store.lastSuccessfulCodegen(for: project.id) else {
                throw AppError(title: "There is no generated code yet", explanation: "Code generation has not succeeded for this project in XRecomp360.", suggestion: "Generate code on the Recompiler page first.")
            }
            guard Self.hasCode(project) else { throw Self.codeIsGone }
            let output = PS5Output(project)
            let name = (try Self.manifest(of: project)).flatMap { try? RexManifestReader.read($0).name } ?? project.rexName
            guard FileManager.default.fileExists(atPath: project.rexFolder.appending(path: "generated/default/sources.cmake").path) else {
                throw AppError(title: "The generated code is at another place", explanation: "The PS5 build reads generated/default in \(project.rexFolder.path), and there is none.", suggestion: "Set out_directory_path to generated/default in the manifest and generate the code again.")
            }
            try createFolder(output.root)
            var changing = kit.environment(tools())
            let start = try await startProgram(project, output, sdk: sdk)
            if isUpdate {
                guard kit.makesUpdates else { throw Self.noConverter }
                try requireFit(project, start, output)
                try createFolder(output.updates)
                try? FileManager.default.removeItem(at: output.updateParts)
                changing["UPDATE_OUT"] = output.updateParts.path
            }
            var gameTitle: String?
            if let reader, let source = project.gameSource, let entrypoint = project.entrypointPath { gameTitle = try? await reader.card(entrypoint, in: source, sdk: sdk).title }
            changing["LOG_TITLE"] = ProjectNaming.titleForLog(project, gameTitle: gameTitle)
            changing["BUILD_NUMBER"] = String(start.number)
            changing["TITLE_ID"] = "0x\(start.titleID)"
            changing["GAME_CHECK"] = "0x\(start.game)"
            changing["MAKER"] = "0x\(String(start.maker, radix: 16))"
            let environment = changing
            await endCleaning()
            var waited = 0
            while await kit.isUsedByAnotherBuild {
                try Task.checkCancellation()
                if waited == 0 { onEvent(.line(OutputLine(.app, "Another build uses the Linux build system. This one starts when it has ended."))) }
                onEvent(.activity(RunActivity("Waiting for another PS5 build to end")))
                waited += 1
                try await Task.sleep(for: .seconds(10))
            }
            kit.removeOldInput()
            try Self.requireSpaceForLinux(kit)
            let wasRunning = await kit.isLinuxRunning, wasLeftOn = await kit.isLinuxLeftOn
            if wasLeftOn { kit.markLinux() }
            func stopLinux() async {
                guard !wasRunning || wasLeftOn else { return }
                if await Task(operation: { await kit.isUsedByAnotherBuild }).value {
                    onEvent(.line(OutputLine(.app, "Another build has started, so the Linux build system stays on.")))
                    return
                }
                let command = ToolCommand(kit.startScript, ["stop"], folder: kit.toolchain, environment: environment)
                // A cancelled task would not start it, so it runs in a task of its own.
                _ = await Task { try? await ProcessRunner.capture(command) }.value
                kit.forgetMark()
            }
            do {
                if !wasRunning {
                    onEvent(.line(OutputLine(.app, "Starting the Linux build system. It stops again after the build.")))
                    let started = try await ProcessRunner.capture(ToolCommand(kit.startScript, [], folder: kit.toolchain, environment: environment))
                    try Task.checkCancellation()
                    guard started.result.succeeded else {
                        throw AppError(title: Self.linuxDidNotStart, explanation: String((started.stdout + "\n" + started.stderr).suffix(600)), suggestion: "Check the build tools on the PS5 Builder page.")
                    }
                    kit.markLinux()
                }
                let command = ToolCommand(kit.buildScript, [project.rexFolder.path, name, output.appID, output.title], folder: output.root, environment: environment)
                let result = try await run(isUpdate ? .ps5Update : .ps5Build, command, project: project, sdk: sdk, isForced: codegen.isForced, parser: PS5OutputParser("Preparing"), onEvent: onEvent) { run, _, _ in
                    if isUpdate {
                        guard FileManager.default.fileExists(atPath: output.updateParts.appending(path: "update.prx").path) else {
                            throw AppError(title: "No update was made", explanation: "There is none at \(output.updateParts.path).", suggestion: "")
                        }
                        try JSONEncoder().encode(start).write(to: output.updateParts.appending(path: "start.json"))
                        run.summary = "The program of update \(start.number) was built"
                        return
                    }
                    guard output.hasProgram else { throw AppError(title: "No PS5 program was made", explanation: "There is none at \(output.program.path).", suggestion: "") }
                    try output.setProgramVersion(kit.appVersion)
                    try output.setBuilt(start)
                    run.summary = "The program for \(output.appID) was built. That does not say that it works on a console"
                }
                await stopLinux()
                if !isUpdate, result.outcome == .succeeded { try await store.keepNumber(StartProgram.text(start.number), of: StartProgram.key(output.appID)) }
                return result
            } catch {
                await stopLinux()
                throw error
            }
        }
    }

    /// Packs the app folder and has the result checked by two programs and a comparison of all files.
    @discardableResult
    public func packageForPS5(_ project: Project, sdk: SDKInstallation, kit: PS5Kit, onEvent: @escaping Handler) async throws -> ToolRun {
        try await exclusive(project) {
            try requireWritable(project)
            try kit.require([kit.packageScript])
            let output = PS5Output(project)
            guard output.hasGame, output.hasProgram else {
                throw AppError(title: "The app folder is not complete", explanation: "\(output.app.path) needs the game's files and the PS5 program.", suggestion: "Do the first two steps.")
            }
            // What a stop in the middle left behind would go into the package.
            for name in try FileManager.default.contentsOfDirectory(atPath: output.app.path) where name.wholeMatch(of: /\.(game|disc[0-9]+|program)-unfinished/) != nil {
                try FileManager.default.removeItem(at: output.app.appending(path: name))
            }
            let addOns = try output.checkedAddOns(titleID: nil)
            for addOn in addOns { try PathValidator.checkSeparate(output.root, role: "PS5 folder", from: addOn.url) }
            try Self.requireSpace(addOns.reduce(1 << 30) { $0 + $1.byteCount }, at: output.app)
            try output.placeAddOns(addOns)
            defer { try? output.removeAddOnCopies() }
            // The packer's own copy exists next to the growing package. It is gone before the package is unpacked for the comparison. Measured with 1 GB.
            try Self.requireSpace(2 * Self.size(output.app) + (2 << 30), at: output.root)
            var tile: Data?
            if !output.hasIcon {
                let game = GameSource(kind: .folder, url: output.game)
                var card: GameCard?
                if let reader, let program = PS5Output.executable(in: output.game) { card = try? await reader.card(program.lastPathComponent, in: game, sdk: sdk) }
                try Task.checkCancellation()
                tile = GameTile.draw(output.title, card, named: output.namesPicture)
                onEvent(.line(OutputLine(.app, "The picture in the PS5 library is \(!GameTile.hasPicture(card) ? "the name of the game" : output.namesPicture ? "the game's own, with its name" : "the game's own, without its name").")))
            }
            let contents = output.contents(project.gameSource, addOns: addOns)
            let made = GameVersion.next(app: output.programVersion, after: GameVersion.higher(output.lastNumber, try await store.lastNumber(of: output.appID)))
            try output.finishApp(tile: tile, number: made.number)
            let command = ToolCommand(kit.packageScript, [output.app.path, output.packages.path], folder: output.root, environment: kit.environment(tools()))
            // A program from forced code stays marked.
            let isForced = try await store.runs(for: project.id, limit: 1_000).first { $0.kind == .ps5Build && $0.outcome == .succeeded }?.isForced ?? false
            let run = try await run(.ps5Package, command, project: project, sdk: sdk, isForced: isForced, parser: PS5OutputParser("Packing"), onEvent: onEvent) { run, _, note in
                guard let package = try output.namePackage() else { throw AppError(title: "No package was made", explanation: "There is none in \(output.packages.path).", suggestion: "") }
                // Only a finished package counts.
                try output.setMade(made)
                try output.setPacked(contents)
                note("Named: \(package.path)")
                note(made.text)
                run.summary = "\(package.lastPathComponent), \(Self.size(package).formatted(.byteCount(style: .file))). Checked on this Mac, not on a console"
            }
            if run.outcome == .succeeded { try await store.keepNumber(made.number, of: output.appID) }
            return run
        }
    }

    /// The PS5 program holds one release of a game, with its DLL files. It starts default.xex.
    func requireOneRelease(_ project: Project) async throws {
        guard project.entrypointPath?.lowercased() == "default.xex" else {
            throw AppError(title: "The PS5 version starts default.xex", explanation: "The executable of this project is \(project.entrypointPath ?? "not chosen").", suggestion: "Choose the folder, package or image with default.xex at its top on the Dashboard.")
        }
        guard try await store.releases(for: project.id).count < 2 else {
            throw AppError(title: "The PS5 version holds one release", explanation: "This project has several releases, and the PS5 build cannot join them.", suggestion: "Make a project for one release.")
        }
    }

    static func requireSpace(_ bytes: Int64, at folder: URL, suggestion: String = "Free some space, or move the project to another disk.") throws {
        guard let free = freeSpace(at: folder), free < bytes else { return }
        throw AppError(title: "There is not enough free space", explanation: "This step needs up to \(bytes.formatted(.byteCount(style: .file))), and \(free.formatted(.byteCount(style: .file))) are free on the disk with \(folder.path).", suggestion: suggestion)
    }

    /// The Linux system grows on the disk with the build tools, which can be another one than the project's. A build that fills it up can damage that system.
    static func requireSpaceForLinux(_ kit: PS5Kit) throws {
        try requireSpace(4 << 30, at: kit.toolchain, suggestion: "Free some space on this disk. The Linux build system is there, also when the project is on another disk.")
    }

    /// The first number counts files that macOS removes when it needs room. It is 0 on disks that are not in a format of Apple's, such as exFAT.
    static func freeSpace(at folder: URL) -> Int64? {
        guard let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) else { return nil }
        return [values.volumeAvailableCapacityForImportantUsage, values.volumeAvailableCapacity.map(Int64.init)].compactMap(\.self).max()
    }

    /// The size of a file, or of all files in a folder.
    public static func size(_ url: URL) -> Int64 {
        func one(_ url: URL) -> Int64 { Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return one(url) }
        var total: Int64 = 0
        for case let file as URL in FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) ?? .init() { total += one(file) }
        return total
    }
}

extension PS5Output {
    public func setHoldsAt30(_ on: Bool) throws { try set("hold_at_30", on ? "1" : "0") }
    public func setShowsPS5Buttons(_ on: Bool) throws { try set(Self.buttonsKey, on ? "true" : "false") }
    /// Off takes the lines away, so that the game runs exactly as without the switch.
    public func setSharpensPicture(_ on: Bool) throws {
        try set(Self.sharpKey, on ? "true" : nil)
        try set(Self.filterKey, on ? "5" : nil)
    }
    public func setSmoothsEdges(_ on: Bool) throws { try set(Self.edgesKey, on ? "fxaa" : nil) }

    /// Without a value the line goes.
    func set(_ key: String, _ value: String?) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = settingValues
        values[key] = value
        let lines = values.map { "\($0)=\($1)\n" }.sorted()
        try Data(lines.joined().utf8).write(to: settings, options: .atomic)
    }

    /// Writes the present title, icon and settings into the app folder, so that changing them needs no new build. `tile` is used when the person chose no icon.
    /// `number` is the version that the PS5 shows for the package.
    func finishApp(tile: Data? = nil, number: String) throws {
        let file = app.appending(path: "sce_sys/param.json")
        do {
            guard var param = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any], var names = param["localizedParameters"] as? [String: Any],
                  let language = names["defaultLanguage"] as? String, var name = names[language] as? [String: Any], param["titleId"] as? String == appID else {
                throw AppError(title: "The app folder is not as expected", explanation: "\(file.path) has another form or app id.", suggestion: "Build the PS5 program again.")
            }
            name["titleName"] = title
            names[language] = name
            param["localizedParameters"] = names
            param["contentVersion"] = number
            try JSONSerialization.data(withJSONObject: param, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: file, options: .atomic)
            let copy = app.appending(path: "settings.txt")
            if FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.removeItem(at: copy) }
            if settingValues.contains(where: { $0 != ("hold_at_30", "0") }) { try FileManager.default.copyItem(at: settings, to: copy) }
            if let picture = hasIcon ? try Data(contentsOf: icon) : tile { try picture.write(to: app.appending(path: "sce_sys/icon0.png"), options: .atomic) }
        } catch {
            throw AppError.wrap(error, title: "The title, icon and settings could not be written", suggestion: "Build the PS5 program again.")
        }
    }

    /// Keeps a picture as the icon: 512 by 512 pixels, cut to a square from its middle. The picture itself is only read.
    public func setIcon(from picture: URL) throws {
        guard let source = CGImageSourceCreateWithURL(picture as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil), let context = GameTile.canvas() else {
            throw AppError(title: "The picture could not be read", explanation: "\(picture.lastPathComponent) is not a picture that macOS knows.", suggestion: "Choose a PNG or JPEG file.")
        }
        GameTile.fill(context, CGRect(x: 0, y: 0, width: GameTile.side, height: GameTile.side), with: image)
        guard let data = GameTile.png(context) else { return }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try data.write(to: icon, options: .atomic)
    }

    public func removeIcon() throws { if hasIcon { try FileManager.default.removeItem(at: icon) } }
}
