import CryptoKit
import Foundation

/// Where the FTP program of the PS5 answers. It never prints itself, so that it cannot get into a log.
public struct ConsoleAddress: Sendable, Equatable, CustomStringConvertible, CustomReflectable {
    public static let standardPort = 2121
    public let host: String
    public let port: Int

    /// Takes what FTP programs show, such as `ftp://192.0.2.20:2121/`. A port in the text wins.
    public init?(_ text: String, port: Int = standardPort) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines), port = port
        if text.lowercased().hasPrefix("ftp://") { text.removeFirst(6) }
        while text.hasSuffix("/") { text.removeLast() }
        if let match = text.wholeMatch(of: /([^:]+):(\d{1,5})/) { (text, port) = (String(match.1), Int(match.2) ?? 0) }
        guard text.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9.\-]*|[0-9A-Fa-f:]*:[0-9A-Fa-f:.]+/) != nil, 1...65_535 ~= port else { return nil }
        (host, self.port) = (text, port)
    }

    public var description: String { "the address of the PS5" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

public struct ConsoleLogin: Sendable, Equatable, CustomStringConvertible, CustomReflectable {
    let name: String, password: String

    /// A line break would be another command.
    public init?(name: String, password: String) {
        guard !name.isEmpty, !(name + password).unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return nil }
        (self.name, self.password) = (name, password)
    }

    public var description: String { "a login" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

public enum SendProblem: Error, Sendable, Equatable {
    case noAnswer, nothingListening, notAllowed, wantsLogin, folder, full, rename, lost, slow, incomplete

    public var text: String {
        switch self {
        case .noAnswer: "No PS5 answered at this address. Check the address and that the PS5 is on. Also check that XRecomp360 is turned on in System Settings > Privacy & Security > Local Network."
        case .nothingListening: "The PS5 answered, but no FTP program is running there. Start NASPkg on the PS5, or another FTP program, and check the port."
        case .notAllowed: "macOS does not let XRecomp360 use your local network. Turn it on in System Settings > Privacy & Security > Local Network, then try again."
        case .wantsLogin: "The FTP program wants a name and password."
        case .folder: "The PS5 did not allow the folder for updates."
        case .full: "The PS5's storage is full."
        case .rename: "The FTP program could not finish the files. The game still uses what it had before. Copy the folder by hand, or use another FTP program."
        case .lost: "The connection was lost. The game still uses what it had before. Try again."
        case .slow: "The PS5 did not answer in time, perhaps because it was busy. The game still uses what it had before. Try again."
        case .incomplete: "The update on this Mac is not complete. Make it again."
        }
    }
}

/// Copies a finished update to the console over FTP, in an order that never leaves half an update where the game would take it.
///
/// It only works in the folder of the one game below `updates`. The size of `update.prx` is no proof: NASPkg shows such a file decrypted, with another size.
/// The proof is that every byte was sent and the console then said that it has the file.
public struct UpdateSender: Sendable {
    static let root = PS5Output.updatesOnConsole

    let address: ConsoleAddress
    let login: ConsoleLogin?
    let logger: AppLogger
    var connectWait = 10.0
    var answerWait = 30.0
    /// The console may stop for a long time while it writes a large file, also after the last byte came.
    var fileWait = 180.0
    var retryWait = 1.0
    /// How long it goes on trying to reach a console that never answered this app. macOS asks about the local network then, and somebody has to read that first.
    public var firstWait = 0.0
    public static let firstWaitForPerson = 60.0

    public struct Sent: Sendable, Equatable {
        public let number: Int
        /// `false` only when the console says so. `nil` is an FTP program that does not tell.
        public let mayRun: Bool?

        /// The PS5 only loads a program that may be run.
        public var warning: String? {
            mayRun == false ? "But the FTP program did not give update.prx the permission to run. If the game says that the update was refused, set the permissions of that file to 777 with your FTP program or PS5Upload." : nil
        }
    }

    public init(address: ConsoleAddress, login: ConsoleLogin?, logger: AppLogger) {
        (self.address, self.login, self.logger) = (address, login, logger)
    }

    /// `update` is the folder that Show in Finder shows.
    ///
    /// A connection that ends is opened again before anybody hears of it, and then everything is sent from the beginning. That is safe, because the game
    /// uses nothing of it before the info file has its name.
    @discardableResult
    public func send(_ update: URL, appID: String, onProgress: @escaping @Sendable (_ sent: Int, _ total: Int) -> Void) async throws -> Sent {
        do {
            let files = try Files(update, appID: appID)
            logger.info("PS5", "Sending update \(files.number) of \(appID) to the PS5")
            let mayRun = try await copyWithRetries(files, appID: appID, onProgress)
            logger.info("PS5", "Update \(files.number) of \(appID) is on the PS5")
            return Sent(number: files.number, mayRun: mayRun)
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            let problem = Self.problem(error)
            logger.warning("PS5", "The update of \(appID) was not sent. \(problem.text)")
            throw problem
        }
    }

    private static func problem(_ error: any Error) -> SendProblem { error as? SendProblem ?? (error as? FTPConnection.Failure == .late ? .slow : .lost) }

    private func copyWithRetries(_ files: Files, appID: String, _ onProgress: @escaping @Sendable (Int, Int) -> Void) async throws -> Bool? {
        let start = ContinuousClock.now
        var time = 1, waited = false
        while true {
            let session = Session(address: address, connectWait: connectWait, answerWait: answerWait, fileWait: fileWait)
            defer { session.close() }
            do { return try await copy(files, appID: appID, session, onProgress) } catch {
                let problem = Self.problem(error), most = problem == .lost ? 3 : [.slow, .nothingListening].contains(problem) ? 2 : 1
                if Task.isCancelled { throw error }
                if session.maybeHeldBack, ContinuousClock.now - start < .seconds(firstWait) {
                    if !waited { logger.info("PS5", "No connection yet. macOS may be asking about the local network, so it tries for up to \(Int(firstWait)) seconds") }
                    waited = true
                    try await Task.sleep(for: .seconds(retryWait))
                    continue
                }
                if most == 1 { throw error }
                logger.warning("PS5", "\(problem == .slow ? "No answer in time" : "The connection ended") at this step: \(session.step). Try \(time) of \(most)")
                guard time < most else { throw problem }
            }
            try await Task.sleep(for: .seconds(retryWait * Double(time)))
            time += 1
        }
    }

    /// Everything is opened before the first byte goes out, and it must be what the info file says.
    private struct Files {
        let number: Int, info: Data, files: [(name: String, data: Data)]

        init(_ update: URL, appID: String) throws {
            let folder = update.appending(path: appID, directoryHint: .isDirectory)
            guard appID.wholeMatch(of: /PPSA\d{5}/) != nil, let info = try? Data(contentsOf: folder.appending(path: "info.bin")), info.count == 184, info.starts(with: Data("XRUPDATE".utf8)) else { throw SendProblem.incomplete }
            func value(_ offset: Int, _ bytes: Int) -> Int { info[offset..<(offset + bytes)].reversed().reduce(0) { $0 << 8 | Int($1) } }
            (number, self.info) = (value(48, 4), info)
            let own = folder.appending(path: StartProgram.folder(number), directoryHint: .isDirectory)
            files = try StartProgram.files.enumerated().map { index, name in
                let start = 56 + 40 * index
                guard let data = try? Data(contentsOf: own.appending(path: name), options: .mappedIfSafe), data.count == value(start, 4), Data(SHA256.hash(data: data)) == info[(start + 8)..<(start + 40)] else { throw SendProblem.incomplete }
                return (name, data)
            }
        }
    }

    private func copy(_ files: Files, appID: String, _ session: Session, _ onProgress: @escaping @Sendable (Int, Int) -> Void) async throws -> Bool? {
        try await session.start(login)
        let game = "\(Self.root)/\(appID)", own = "\(game)/\(StartProgram.folder(files.number))"
        session.step = "making the folder"
        for folder in ["/data/xrecomp360", Self.root, game, own] { try await session.makeFolder(folder) }
        for folder in [game, own] { try await session.allowAll(folder) }
        let total = files.files.reduce(files.info.count) { $0 + $1.data.count }
        var before = 0
        for file in files.files {
            let done = before
            try await session.store(file.data, "\(own)/\(file.name)") { onProgress(done + $0, total) }
            before += file.data.count
        }
        let program = "\(own)/\(StartProgram.files[0])", mode = try await session.mode(of: program), mayRun = mode.map { $0 & 0o001 != 0 }
        if mayRun == false { logger.warning("PS5", "The PS5 may refuse the update, because update.prx has the permissions \(String(mode ?? 0, radix: 8)) there and needs 777") } else {
            logger.info("PS5", mode.map { "update.prx has the permissions \(String($0, radix: 8)) on the PS5" } ?? "The FTP program does not tell the permissions of update.prx")
        }
        // The game sees the update from this moment on.
        let done = before
        try await session.store(files.info, "\(game)/info.bin", checksSize: true) { onProgress(done + $0, total) }
        // The game has its update now, so nothing after this is a failure.
        do { try await clean(session, game: game, number: files.number) } catch { if Task.isCancelled { logger.info("PS5", "Older updates stay on the PS5 until the next one is sent") } }
        await session.quit()
        return mayRun
    }

    /// Removes older updates. The last one before stays, because the game may still run it. Only files with our own names are ever deleted.
    private func clean(_ session: Session, game: String, number: Int) async throws {
        let older = Set(try await session.names(in: game).compactMap { name in name.wholeMatch(of: /update-([1-9]\d{0,7})/).flatMap { Int($0.1) } }).filter { $0 < number }.sorted()
        for old in older.dropLast() {
            let folder = "\(game)/\(StartProgram.folder(old))"
            for name in StartProgram.files { for end in ["", ".part"] { _ = try await session.ask("DELE \(folder)/\(name)\(end)") } }
            _ = try await session.ask("RMD \(folder)")
        }
    }
}

/// The few commands that an update needs.
private final class Session {
    private let address: ConsoleAddress, connectWait: Double, answerWait: Double, fileWait: Double
    private let control: FTPConnection
    /// What it was doing, for the log. Never with the address.
    var step = "connecting"
    /// Nothing came from the console, not even a refusal. That is also so while macOS does not let the app use the local network.
    private(set) var maybeHeldBack = false

    init(address: ConsoleAddress, connectWait: Double, answerWait: Double, fileWait: Double) {
        (self.address, self.connectWait, self.answerWait, self.fileWait) = (address, connectWait, answerWait, fileWait)
        control = FTPConnection(host: address.host, port: UInt16(address.port))
    }

    func close() { control.close() }

    func start(_ login: ConsoleLogin?) async throws {
        do { try await control.open(wait: connectWait) } catch FTPConnection.Failure.refused { throw SendProblem.nothingListening } catch FTPConnection.Failure.notAllowed {
            maybeHeldBack = true
            throw SendProblem.notAllowed
        } catch let error as FTPConnection.Failure where error != .lost {
            maybeHeldBack = true
            throw SendProblem.noAnswer
        }
        step = "waiting for the greeting"
        // Another program that listens there says something else, or nothing.
        var hello = 0
        do { hello = try await answer().code } catch { maybeHeldBack = error is FTPConnection.Failure }
        guard hello == 220 else {
            try Task.checkCancellation()
            throw SendProblem.nothingListening
        }
        var reply = try await ask("USER \(login?.name ?? "anonymous")")
        if reply.code == 331 { reply = try await ask("PASS \(login?.password ?? "anonymous")") }
        guard reply.code == 230 || reply.code == 202 else { throw SendProblem.wantsLogin }
        guard try await ask("TYPE I").code == 200 else { throw SendProblem.lost }
    }

    func quit() async { _ = try? await ask("QUIT", wait: 2) }

    @discardableResult func ask(_ command: String, wait: Double? = nil) async throws -> (code: Int, text: String) {
        try await control.send(Data((command + "\r\n").utf8), wait: answerWait)
        return try await answer(wait: wait)
    }

    private func answer(wait: Double? = nil) async throws -> (code: Int, text: String) {
        let last = try await answerLines(wait: wait).last ?? ""
        return (Int(last.prefix(3)) ?? 0, last)
    }

    private func answerLines(wait: Double? = nil) async throws -> [String] {
        var first: String?, lines: [String] = []
        for _ in 0..<200 {
            let line = try await control.line(wait: wait ?? answerWait), code = String(line.prefix(3))
            guard first != nil || Int(code) != nil && code.count == 3 else { throw SendProblem.lost }
            lines.append(line)
            if first ?? code == code, line.dropFirst(3).first != "-", Int(code) != nil { return lines }
            first = first ?? code
        }
        throw SendProblem.lost
    }

    /// It can be there already, and programs answer that in different ways.
    func makeFolder(_ path: String) async throws {
        if try await ask("MKD \(path)").code / 100 == 2 { return }
        guard try await ask("CWD \(path)").code / 100 == 2 else { throw SendProblem.folder }
    }

    /// Every program may then replace and delete it, and the PS5 only loads an `update.prx` that may be run. Not every FTP program knows this, and then it goes without.
    func allowAll(_ path: String) async throws { try await ask("SITE CHMOD 777 \(path)") }

    /// The permissions as the console has them, or `nil` when the FTP program does not tell.
    func mode(of path: String) async throws -> Int? {
        step = "looking at the permissions"
        try await control.send(Data("MLST \(path)\r\n".utf8), wait: answerWait)
        let lines = try await answerLines()
        if lines.last?.hasPrefix("250") == true, let mode = lines.lazy.compactMap({ $0.firstMatch(of: /unix\.mode=([0-7]{3,5});/.ignoresCase()) }).first { return Int(mode.1, radix: 8) }
        guard let shown = try await list(path).first?.firstMatch(of: /^-([r-][w-][xsS-])([r-][w-][xsS-])([r-][w-][xtT-])/) else { return nil }
        return "\(shown.1)\(shown.2)\(shown.3)".reduce(0) { $0 << 1 | ("-ST".contains($1) ? 0 : 1) }
    }

    /// Only the port of the answer counts. The connection goes to the address that the person typed.
    private func openData() async throws -> FTPConnection {
        var port: Int?
        let long = try await ask("EPSV")
        if long.code == 229 { port = long.text.firstMatch(of: /\|\|\|(\d{1,5})\|/).flatMap { Int($0.1) } } else {
            let short = try await ask("PASV")
            if short.code == 227 { port = short.text.firstMatch(of: /\d+,\d+,\d+,\d+,(\d{1,3}),(\d{1,3})/).flatMap { match in Int(match.1).flatMap { high in Int(match.2).map { high * 256 + $0 } } } }
        }
        guard let port, 1...65_535 ~= port else { throw SendProblem.lost }
        let data = FTPConnection(host: address.host, port: UInt16(port))
        do { try await data.open(wait: connectWait) } catch {
            data.close()
            throw Task.isCancelled ? CancellationError() : SendProblem.lost as any Error
        }
        return data
    }

    /// Writes beside the old file and takes its name when all of it is there.
    func store(_ data: Data, _ path: String, checksSize: Bool = false, _ onSent: (Int) -> Void) async throws {
        let part = path + ".part", name = path.split(separator: "/").last ?? ""
        step = "opening the connection for \(name)"
        let line = try await openData()
        defer { line.close() }
        try check(try await ask("STOR \(part)").code, [125, 150], other: .folder)
        do {
            var start = 0
            while start < data.count {
                let end = min(start + 1 << 18, data.count)
                step = "sending \(name), \(start) of \(data.count) bytes sent"
                try await line.send(data[start..<end], wait: fileWait)
                start = end
                onSent(start)
            }
            step = "ending \(name), all \(data.count) bytes sent"
            try await line.send(nil, isLast: true, wait: fileWait)
        } catch {
            try Task.checkCancellation()
            // The console says why it stopped, when it still can.
            if let code = try? await answer(wait: 3).code { try check(code, [], other: .lost) }
            throw error
        }
        step = "waiting until the PS5 has stored \(name), all \(data.count) bytes sent"
        try check(try await answer(wait: fileWait).code, [226, 250], other: .lost)
        step = "giving \(name) its permissions and its name"
        if checksSize {
            let size = try await ask("SIZE \(part)")
            if size.code == 213, Int(size.text.dropFirst(4).trimmingCharacters(in: .whitespaces)) != data.count { throw SendProblem.lost }
        }
        try await allowAll(part)
        guard try await ask("RNFR \(part)").code == 350, try await ask("RNTO \(path)").code == 250 else { throw SendProblem.rename }
    }

    private func check(_ code: Int, _ good: [Int], other: SendProblem) throws {
        if good.contains(code) { return }
        throw code == 452 || code == 552 ? SendProblem.full : other
    }

    /// The last word of each line, so names with a space are never ours.
    func names(in path: String) async throws -> [String] { try await list(path).compactMap { $0.split(separator: " ").last.map(String.init) } }

    private func list(_ path: String) async throws -> [String] {
        let line = try await openData()
        defer { line.close() }
        guard [125, 150].contains(try await ask("LIST \(path)").code) else { return [] }
        var all = Data()
        while all.count < 1 << 20, let more = try await line.receive(wait: answerWait) { all.append(more) }
        guard [226, 250].contains(try await answer().code) else { return [] }
        return String(decoding: all, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
    }
}
