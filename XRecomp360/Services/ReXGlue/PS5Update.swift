import CryptoKit
import Foundation

/// What a program says about itself for small updates. The installed program looks for a newer one on the console's storage and only takes one that fits.
/// `xrecomp360-ps5-runtime/rexglue/app/update.h` is its side.
struct StartProgram: Codable, Equatable {
    /// Counts the programs of an app id. An update must have a higher one than the installed program.
    var number: Int
    /// Eight hexadecimal digits.
    var titleID: String
    /// The first eight bytes of the SHA-256 of default.xex, as 16 hexadecimal digits.
    var game: String
    /// Two computers count for themselves, so an update of the one does not fit a package of the other. It is another number for each app id.
    var maker: Int = 0

    /// The files of an update in the order of the info file. The program comes first.
    static let files = ["update.prx", "settings.txt", "names.bin"]

    /// The library keeps these in its list of version numbers, so that they stay when a project was removed and made again.
    static func key(_ appID: String) -> String { "\(appID) program" }
    static func makerKey(_ appID: String) -> String { "\(appID) maker" }
    static func text(_ number: Int) -> String { String(format: "%02d.%03d.%03d", number / 1_000_000 % 100, number / 1_000 % 1_000, number % 1_000) }
    static func number(_ text: String?) -> Int { text.flatMap { Int($0.replacing(".", with: "")) } ?? 0 }

    /// The folder of the files, next to `info.bin`. The console can still run the update before while a new one is copied.
    static func folder(_ number: Int) -> String { "update-\(number)" }

    /// The file `info.bin`, without which the console sees no update. `base` is the oldest installed program that it fits, and `files` are the sizes and SHA-256 of the files.
    func info(appID: String, base: Int, files: [(size: Int, checksum: Data)]) -> Data {
        var data = Data("XRUPDATE".utf8)
        func add(_ value: some FixedWidthInteger) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        add(UInt32(3))
        add(UInt32(titleID, radix: 16) ?? 0)
        data.append(Data(appID.utf8.prefix(16)))
        data.append(Data(count: 32 - data.count))
        add(UInt64(game, radix: 16) ?? 0)
        for number in [maker, base, number, 0] { add(UInt32(number)) }
        for file in files {
            add(UInt64(file.size))
            data.append(file.checksum)
        }
        add(UInt32(0))
        add(data.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 })
        return data
    }
}

/// What a package holds besides the program. An update cannot change any of it.
struct PackageContents: Codable, Equatable {
    var name: String
    /// The checksum of the picture that the person chose.
    var picture: String?
    var addOns: [String]
    /// The size of each disc, in their order. A folder has none.
    var discs: [Int]
}

/// Why a small update cannot be made for a game.
public enum UpdateRefusal: Sendable, Equatable {
    case noPackage, otherGame, otherDiscs, addOns, name, picture

    /// False when only the change since the last package is in the way.
    public var needsFirstPackage: Bool { self == .noPackage }

    public var title: String { self == .noPackage ? "Needs one full .pkg first" : "This change needs a new .pkg" }

    public var text: String {
        switch self {
        case .noPackage: "This game was made before XRecomp360 v0.6.1, so it does not look for updates yet. Make a new .pkg and install it once. After that, small updates work."
        case .otherGame, .otherDiscs: "The game files are not the ones that the .pkg was made from."
        case .addOns: "The add-ons (DLC) changed, and an update can't hold them."
        case .name: "The name changed. The PS5 takes the name and picture from the .pkg."
        case .picture: "The picture changed. The PS5 takes the name and picture from the .pkg."
        }
    }

    var error: AppError { AppError(title: title, explanation: text, suggestion: "Make a new .pkg and install it. Later updates then fit it.") }
}

extension PS5Output {
    /// Where the console looks for updates. The game makes the folder at its first start.
    public static let updatesOnConsole = "/data/xrecomp360/updates"

    /// What the build made, before it is finished.
    var updateParts: URL { updates.appending(path: ".parts-unfinished", directoryHint: .isDirectory) }
    var updateName: String { "Update for \(Self.fileName(title))" }

    func contents(_ source: GameSource?, addOns: [GameAddOn]) -> PackageContents {
        let sources = source.flatMap { try? parts($0) }?.map(\.source) ?? []
        return PackageContents(name: title, picture: (try? Data(contentsOf: icon)).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() },
                               addOns: addOns.map { "\($0.fileName) \($0.byteCount)" }.sorted(), discs: sources.map { $0.kind == .folder ? 0 : File($0.url)?.byteCount ?? 0 })
    }

    /// What can be said without reading the game. A disc that is not connected now does not count as another one.
    public func updateRefusal(_ source: GameSource?) -> UpdateRefusal? {
        guard packed != nil, let before = packedContents else { return .noPackage }
        let now = contents(source, addOns: addOns)
        if before.name != now.name { return .name }
        if before.picture != now.picture { return .picture }
        if before.addOns != now.addOns { return .addOns }
        if before.discs.count != now.discs.count || zip(before.discs, now.discs).contains(where: { $0 != $1 && $1 != 0 }) { return .otherDiscs }
        return nil
    }
}

extension Recompiler {
    /// Stops before the long part when an update could not fit the package that was made last.
    func requireUpdate(_ project: Project, sdk: SDKInstallation, kit: PS5Kit) async throws {
        guard kit.makesUpdates else { throw Self.noConverter }
        let output = PS5Output(project)
        // Without a package, the reason is not a changed game.
        if let refusal = output.updateRefusal(project.gameSource) { throw refusal.error }
        try await requireUnchangedSource(project)
        try requireFit(project, try await startProgram(project, output, sdk: sdk), output)
    }

    func requireFit(_ project: Project, _ start: StartProgram, _ output: PS5Output) throws {
        if let refusal = output.updateRefusal(project.gameSource) { throw refusal.error }
        guard let packed = output.packed, packed.game == start.game, packed.titleID == start.titleID, packed.maker == start.maker else { throw UpdateRefusal.otherGame.error }
    }

    static let noConverter = AppError(title: "Small updates are not set up", explanation: "One tool is missing. Making a .pkg still works.", suggestion: "Choose Continue Setup on the Game Updates page.")

    /// The next program of this game.
    func startProgram(_ project: Project, _ output: PS5Output, sdk: SDKInstallation) async throws -> StartProgram {
        let last = StartProgram.number(try await store.lastNumber(of: StartProgram.key(output.appID)))
        let number = 1 + max(last, output.built?.number ?? 0, output.packed?.number ?? 0, output.lastUpdate ?? 0)
        let key = StartProgram.makerKey(output.appID)
        var maker = StartProgram.number(try await store.lastNumber(of: key))
        if maker == 0 {
            maker = .random(in: 1...99_999_999)
            try await store.keepNumber(StartProgram.text(maker), of: key)
        }
        if let reader, let source = project.gameSource, let entrypoint = project.entrypointPath {
            let info = try await reader.read(entrypoint, in: source, sdk: sdk)
            return StartProgram(number: number, titleID: Self.hex(info.titleID, 8), game: Self.hex(info.sha256, 16), maker: maker)
        }
        // Only tests have no reader. The file is the same as in the image.
        let folder = project.gameSource.flatMap { $0.kind == .folder ? $0.url : nil } ?? output.game
        let sum = try PS5Output.executable(in: folder).map { try Self.checksum($0).map { String(format: "%02x", $0) }.joined() }
        return StartProgram(number: number, titleID: Self.hex(nil, 8), game: Self.hex(sum, 16), maker: maker)
    }

    private static func hex(_ text: String?, _ digits: Int) -> String {
        let text = (text ?? "").uppercased().prefix(digits)
        return UInt64(text, radix: 16) == nil || text.count != digits ? String(repeating: "0", count: digits) : String(text)
    }

    static func checksum(_ file: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var sha = SHA256()
        while let part = try handle.read(upToCount: 1 << 20), !part.isEmpty { sha.update(data: part) }
        return Data(sha.finalize())
    }

    /// Finishes the program that the build made and puts it into a folder, ready to be copied to the console.
    func finishUpdate(_ project: Project, sdk: SDKInstallation, kit: PS5Kit, onEvent: @escaping Handler) async throws -> ToolRun {
        try await exclusive(project) {
            try requireWritable(project)
            try kit.require([kit.updateScript, kit.packageScript])
            let output = PS5Output(project), files = FileManager.default, parts = output.updateParts
            guard let data = try? Data(contentsOf: parts.appending(path: "start.json")), let start = try? JSONDecoder().decode(StartProgram.self, from: data), let packed = output.packed else {
                throw AppError(title: "The program of the update is missing", explanation: "There is none in \(parts.path).", suggestion: "Choose Make Update again.")
            }
            try requireFit(project, start, output)
            let raw = parts.appending(path: "update.prx"), finished = parts.appending(path: "finished.prx")
            try Self.requireSpace(6 * Self.size(raw) + (1 << 30), at: output.root)
            defer { try? files.removeItem(at: parts) }
            let command = ToolCommand(kit.updateScript, [raw.path, finished.path], folder: output.root, environment: kit.environment(tools()))
            let isForced = try await store.runs(for: project.id, limit: 1_000).first { $0.kind == .ps5Update && $0.outcome == .succeeded }?.isForced ?? false
            let run = try await run(.ps5Update, command, project: project, sdk: sdk, isForced: isForced, parser: PS5OutputParser("Finishing"), onEvent: onEvent) { run, _, note in
                let whole = parts.appending(path: output.updateName, directoryHint: .isDirectory), folder = whole.appending(path: output.appID, directoryHint: .isDirectory)
                let own = folder.appending(path: StartProgram.folder(start.number), directoryHint: .isDirectory)
                try files.createDirectory(at: own, withIntermediateDirectories: true)
                try files.moveItem(at: finished, to: own.appending(path: "update.prx"))
                try files.moveItem(at: parts.appending(path: "names.bin"), to: own.appending(path: "names.bin"))
                try Data(output.updateSettings(start.number).utf8).write(to: own.appending(path: "settings.txt"))
                let sums = try StartProgram.files.map { (size: Int(Self.size(own.appending(path: $0))), checksum: try Self.checksum(own.appending(path: $0))) }
                try start.info(appID: output.appID, base: packed.number, files: sums).write(to: folder.appending(path: "info.bin"))
                // Programs that copy files mostly keep these, and then every program on the console may replace the files and delete them.
                for item in [folder, own, folder.appending(path: "info.bin")] + StartProgram.files.map({ own.appending(path: $0) }) { try files.setAttributes([.posixPermissions: 0o777], ofItemAtPath: item.path) }
                try Data(Self.howTo(output, start.number).utf8).write(to: whole.appending(path: "How to use this update.txt"))
                for old in try files.contentsOfDirectory(at: output.updates, includingPropertiesForKeys: nil) where files.fileExists(atPath: old.appending(path: "\(output.appID)/info.bin").path) { try files.removeItem(at: old) }
                let place = output.updates.appending(path: output.updateName, directoryHint: .isDirectory)
                try files.moveItem(at: whole, to: place)
                try output.setUpdate(start.number)
                note("Ready: \(place.path)")
                run.summary = "Update \(start.number), \(Self.size(place).formatted(.byteCount(style: .file))), for the .pkg with program \(packed.number). Checked on this Mac, not on a console"
            }
            if run.outcome == .succeeded { try await store.keepNumber(StartProgram.text(start.number), of: StartProgram.key(output.appID)) }
            return run
        }
    }

    private static func howTo(_ output: PS5Output, _ number: Int) -> String {
        """
        Update \(number) for \(output.title)

        It renews the program and the settings of the game. The game must be installed from the .pkg that XRecomp360 made last, on the same computer.
        It holds code made from your game. It is for your own console and not for sharing.

        1. Close the game on the PS5.
        2. Copy the folder \(output.appID) into this folder on the PS5, with PS5Upload or an FTP program:
           \(PS5Output.updatesOnConsole)/
           If there is a folder \(output.appID) already, put the new files into it.
        3. Wait until everything is copied, then start the game.
        4. A message says "update \(number) started". If it says "installed program started", a second message says why the update was not used.
           If the console refused it, set the permissions of update.prx in the folder update-\(number) to 777 with PS5Upload, then start the game again.

        Leave the folder on the PS5. The game loads the update from it at every start.
        For the next update, close the game and copy the new folder the same way. You don't need to delete anything.

        Only if you no longer want the update: close the game and delete the folder \(output.appID) in \(PS5Output.updatesOnConsole)/.
        The game then starts the program from the .pkg again. Your saves are not in that folder.
        If the PS5 says that permission is denied, set the permissions of that folder to 777 in PS5Upload first.

        The name, the picture and the add-ons stay those of the .pkg.

        """
    }
}

extension PS5Output {
    /// All of them, because they replace the ones in the package. It always has a line, so that a file that was not copied is noticed.
    func updateSettings(_ number: Int) -> String {
        (["# Settings of update \(number)"] + settingValues.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }).joined(separator: "\n") + "\n"
    }
}
