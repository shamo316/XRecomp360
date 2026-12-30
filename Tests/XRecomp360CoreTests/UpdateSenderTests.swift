import CryptoKit
import Foundation
import os
import Testing
@testable import XRecomp360Core

/// Everything here runs on this Mac against `TestFTPServer`.
@Suite struct UpdateSenderTests {
    let sandbox: Sandbox
    let logger: AppLogger
    private let appID = "PPSA99423"

    init() throws {
        sandbox = try Sandbox()
        logger = AppLogger(folder: sandbox.url("logs"), minimumLevel: .debug)
    }

    private func update(_ number: Int, size: Int = 700_000) throws -> URL {
        let whole = sandbox.url("made-\(number)"), own = "made-\(number)/\(appID)/update-\(number)"
        try sandbox.file("\(own)/update.prx", String(repeating: "\(number % 10)", count: size))
        try sandbox.file("\(own)/settings.txt", "# Settings of update \(number)\n")
        try sandbox.file("\(own)/names.bin", "names \(number)")
        let files = try StartProgram.files.map { (size: Int(Recompiler.size(sandbox.url("\(own)/\($0)"))), checksum: try Recompiler.checksum(sandbox.url("\(own)/\($0)"))) }
        try StartProgram(number: number, titleID: "4D5307E6", game: "1122334455667788", maker: 7).info(appID: appID, base: 1, files: files).write(to: sandbox.url("made-\(number)/\(appID)/info.bin"))
        return whole
    }

    /// A console with other games, saves and shaders, for seeing that nothing else is touched.
    private func console(_ name: String) throws -> URL {
        for file in ["saves/PPSA99423/save.bin", "shaders/PPSA99423.bin", "updates/PPSA99001/info.bin", "updates/PPSA99001/update-1/update.prx"] { try sandbox.file("\(name)/xrecomp360/\(file)", "other \(file)") }
        return sandbox.url(name)
    }

    private func others(_ data: URL) throws -> [String: Data] {
        var found: [String: Data] = [:]
        for case let file as URL in FileManager.default.enumerator(at: data, includingPropertiesForKeys: nil)! where !file.path.contains("updates/\(appID)") {
            found[String(file.path.dropFirst(data.path.count))] = (try? Data(contentsOf: file)) ?? Data()
        }
        return found
    }

    /// What the game does at its start: it takes the update of the info file only when every file fits.
    private func runs(_ data: URL) -> Int? {
        let game = data.appending(path: "xrecomp360/updates/\(appID)")
        guard let info = try? Data(contentsOf: game.appending(path: "info.bin")), info.count == 184 else { return nil }
        let number = Int(info[48]) | Int(info[49]) << 8
        for (index, name) in StartProgram.files.enumerated() {
            guard let sum = try? Recompiler.checksum(game.appending(path: "update-\(number)/\(name)")), sum == info[(64 + 40 * index)..<(96 + 40 * index)] else { return -1 }
        }
        return number
    }

    private func sender(_ server: TestFTPServer, login: ConsoleLogin? = nil) throws -> UpdateSender {
        var sender = UpdateSender(address: try #require(ConsoleAddress("127.0.0.1", port: server.port)), login: login, logger: logger)
        (sender.connectWait, sender.answerWait, sender.fileWait, sender.retryWait) = (2, 2, 4, 0.01)
        return sender
    }

    private func problem(_ data: URL, _ habits: TestFTPServer.Habits, _ update: URL, login: ConsoleLogin? = nil) async throws -> SendProblem? {
        let server = try TestFTPServer(data: data, habits)
        defer { server.stop() }
        do { try await sender(server, login: login).send(update, appID: appID) { _, _ in } } catch { return error as? SendProblem }
        return nil
    }

    @Test(arguments: [true, false]) func sendsUpdatesOneAfterTheOther(hasEPSV: Bool) async throws {
        let data = try console("data"), before = try others(data), server = try TestFTPServer(data: data, .init(hasEPSV: hasEPSV))
        defer { server.stop() }
        let progress = OSAllocatedUnfairLock(initialState: [(Int, Int)]())
        for number in 2...5 {
            #expect(try await sender(server).send(try update(number), appID: appID) { sent, total in progress.withLock { $0.append((sent, total)) } } == .init(number: number, mayRun: true))
            #expect(runs(data) == number)
        }
        let game = data.appending(path: "xrecomp360/updates/\(appID)")
        #expect(try FileManager.default.contentsOfDirectory(atPath: game.path).sorted() == ["info.bin", "update-4", "update-5"], "The one before stays, because the game may still run it")
        #expect(try others(data) == before)
        #expect(try FileManager.default.attributesOfItem(atPath: game.appending(path: "update-5").path)[.posixPermissions] as? Int == 0o777)
        let steps = progress.withLock { $0 }
        #expect(steps.last.map { $0.0 == $0.1 } == true && steps.allSatisfy { $0.0 <= $0.1 } && steps.count > 12)
        let commands = server.commands
        #expect(!commands.contains { $0.hasPrefix("SITE SELF") || $0.hasPrefix("RETR") || ($0.hasPrefix("SIZE") && !$0.hasSuffix("/info.bin.part")) })
        #expect(commands.filter { $0.contains("/data") && !$0.contains("updates/\(appID)") }.allSatisfy { ["MKD /data/xrecomp360", "MKD /data/xrecomp360/updates", "CWD /data/xrecomp360", "CWD /data/xrecomp360/updates"].contains($0) })
    }

    @Test func leavesWhatIsNotItsOwn() async throws {
        let data = try console("data"), folder = "data/xrecomp360/updates/\(appID)"
        for name in ["update-1/mine.txt", "update-2/update.prx", "update-3/update.prx", "update-09/update.prx", "update-x/update.prx", "update-99/update.prx", "notes/update-1"] { try sandbox.file("\(folder)/\(name)", "x") }
        #expect(try await problem(data, .init(), update(7)) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: sandbox.url(folder).path).sorted() == ["info.bin", "notes", "update-09", "update-1", "update-3", "update-7", "update-99", "update-x"])
        #expect(FileManager.default.fileExists(atPath: sandbox.url("\(folder)/update-1/mine.txt").path))
    }

    /// Whatever ends the connection, the game finds the old update or the new one, and the next try works.
    @Test func aCutNeverLeavesHalfAnUpdate() async throws {
        let cuts: [(String, Int)] = [("USER", 1), ("TYPE", 1), ("MKD", 3), ("MKD", 4), ("SITE", 2), ("EPSV", 1), ("STOR", 1), ("RNFR", 1), ("RNTO", 1), ("STOR", 2), ("RNTO", 3), ("STOR", 4), ("SIZE", 1), ("RNTO", 4)]
        let old = try update(2), new = try update(3)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, cut) in cuts.enumerated() {
                group.addTask {
                    let data = try console("cut-\(index)")
                    #expect(try await problem(data, .init(), old) == nil)
                    let before = try others(data)
                    let found = try await problem(data, .init(cut: cut), new)
                    #expect(found == .lost, "\(cut) \(String(describing: found))")
                    #expect(runs(data) == 2, "\(cut)")
                    #expect(try await problem(data, .init(), new) == nil, "\(cut)")
                    #expect(try runs(data) == 3 && others(data) == before, "\(cut)")
                }
            }
            for limit in [0, 300_000, 699_999] {
                group.addTask {
                    let data = try console("bytes-\(limit)")
                    #expect(try await problem(data, .init(), old) == nil)
                    #expect(try await problem(data, .init(cutAfterBytes: limit), new) == .lost, "\(limit)")
                    #expect(runs(data) == 2, "\(limit)")
                }
            }
            // After info.bin the update is there, so a cut is no failure any more.
            group.addTask {
                let data = try console("late")
                #expect(try await problem(data, .init(cut: ("LIST", 1)), new) == nil && runs(data) == 3)
            }
            try await group.waitForAll()
        }
    }

    @Test func saysWhatIsWrong() async throws {
        let update = try update(2), data = try console("data"), login = ConsoleLogin(name: "me", password: "secret word")
        #expect(try await problem(data, .init(refuses: ["MKD", "CWD"]), update) == .folder)
        #expect(try await problem(data, .init(refuses: ["STOR"]), update) == .folder)
        #expect(try await problem(data, .init(refuses: ["RNTO"]), update) == .rename)
        #expect(try await problem(data, .init(room: 0), update) == .full)
        #expect(try await problem(data, .init(room: 100_000), update) == .full)
        #expect(try await problem(data, .init(login: ("me", "secret word")), update) == .wantsLogin)
        #expect(try await problem(data, .init(login: ("me", "other")), update, login: login) == .wantsLogin)
        #expect(try await problem(data, .init(silentAt: "TYPE"), update) == .slow)
        #expect(try await problem(data, .init(hello: "SSH-2.0"), update) == .nothingListening)
        #expect(runs(data) == nil)
        // A program that cannot set permissions or tell them is no failure.
        #expect(try await problem(data, .init(refuses: ["SITE"]), update) == nil)
        #expect(try await problem(data, .init(login: ("me", "secret word"), refuses: ["SIZE", "LIST"]), update, login: login) == nil)
        #expect(runs(data) == 2)

        let server = try TestFTPServer(data: data)
        let gone = try sender(server)
        server.stop()
        await #expect(throws: SendProblem.nothingListening) { try await gone.send(update, appID: appID) { _, _ in } }
        try sandbox.file("made-2/\(appID)/update-2/settings.txt", "changed")
        await #expect(throws: SendProblem.incomplete) { try await gone.send(update, appID: appID) { _, _ in } }
        await #expect(throws: SendProblem.incomplete) { try await gone.send(update, appID: "../saves") { _, _ in } }
    }

    private func mode(_ file: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int }

    /// The PS5 answers 0x8002000d to an update.prx that may not be run.
    @Test(arguments: [true, false]) func everythingMayBeRun(hasMLST: Bool) async throws {
        let update = try update(2)
        func send(_ name: String, _ habits: TestFTPServer.Habits) async throws -> (sent: UpdateSender.Sent, folder: URL, commands: [String]) {
            let data = try console(name), server = try TestFTPServer(data: data, habits)
            defer { server.stop() }
            let sent = try await sender(server).send(update, appID: appID) { _, _ in }
            #expect(runs(data) == 2)
            return (sent, data.appending(path: "xrecomp360/updates/\(appID)"), server.commands)
        }
        for new in [0o600, 0o666, 0o755] as [mode_t] {
            let (sent, folder, commands) = try await send("new-\(new)", .init(newFiles: new, hasMLST: hasMLST))
            #expect(sent.mayRun == true && sent.warning == nil)
            for path in ["", "info.bin", "update-2", "update-2/update.prx", "update-2/settings.txt", "update-2/names.bin"] { #expect(try mode(folder.appending(path: path)) == 0o777, "\(path)") }
            let last = try #require(commands.firstIndex { $0.hasPrefix("RNTO") && $0.hasSuffix("/info.bin") })
            #expect(commands.lastIndex { $0.hasPrefix("SITE CHMOD") }! < last && commands.lastIndex { $0.hasPrefix("MLST") }! < last, "The game sees the update only after that")
            #expect(commands.filter { $0.hasPrefix("SITE") }.allSatisfy { $0.hasPrefix("SITE CHMOD 777 /data/xrecomp360/updates/\(appID)") })
        }
        // Without SITE CHMOD it depends on what new files get.
        let refused = try await send("refused", .init(refuses: ["SITE"], newFiles: 0o666, hasMLST: hasMLST)).sent
        #expect(refused.mayRun == false && refused.warning?.contains("777") == true)
        let open = try await send("open", .init(refuses: ["SITE"], newFiles: 0o777, hasMLST: hasMLST)).sent
        #expect(open.mayRun == true && open.warning == nil)
        let silent = try await send("silent", .init(refuses: ["SITE", "MLST", "LIST"])).sent
        #expect(silent.mayRun == nil && silent.warning == nil)
    }

    @Test func aLostConnectionIsOpenedAgain() async throws {
        let update = try update(2)
        for (index, cut) in [("USER", 1), ("MKD", 2), ("EPSV", 1), ("STOR", 1), ("SITE", 3), ("RNTO", 1), ("MLST", 1), ("RNTO", 4)].enumerated() {
            #expect(try await problem(console("once-\(index)"), .init(cut: cut, badConnections: 2), update) == nil, "\(cut)")
            #expect(runs(sandbox.url("once-\(index)")) == 2)
        }
        #expect(try await problem(console("bytes"), .init(cutAfterBytes: 300_000, badConnections: 1), update) == nil)
        #expect(try await problem(console("no answer"), .init(silentAt: "RNFR", badConnections: 1), update) == nil)
        // A console that stores for longer than it takes to answer a command.
        let slow = try TestFTPServer(data: console("slow"), .init(storing: 3))
        defer { slow.stop() }
        #expect(try await sender(slow).send(update, appID: appID) { _, _ in }.number == 2 && slow.commands.filter { $0.hasPrefix("USER") }.count == 1)
        // What does not come from the connection is said at once.
        let full = try TestFTPServer(data: console("full"), .init(room: 0))
        defer { full.stop() }
        await #expect(throws: SendProblem.full) { try await sender(full).send(update, appID: appID) { _, _ in } }
        #expect(full.commands.filter { $0.hasPrefix("USER") }.count == 1)
        logger.file.flush()
        let text = try String(contentsOf: logger.currentFile, encoding: .utf8)
        #expect(text.contains("The connection ended at this step: ") && text.contains(" update.prx, ") && text.contains("No answer in time at this step: giving update.prx its permissions and its name. Try 1 of 2"))
    }

    /// While macOS asks about the local network, nothing gets through.
    @Test func waitsForAPersonAtTheFirstConnection() async throws {
        let update = try update(2)
        for (name, first, expected) in [("patient", 10.0, nil), ("known", 0, SendProblem.nothingListening)] as [(String, Double, SendProblem?)] {
            let data = try console(name), server = try TestFTPServer(data: data, .init(badConnections: 5, closesAtOnce: true))
            defer { server.stop() }
            var patient = try sender(server)
            patient.firstWait = first
            var found: SendProblem?
            do { try await patient.send(update, appID: appID) { _, _ in } } catch { found = error as? SendProblem }
            #expect(found == expected && runs(data) == (expected == nil ? 2 : nil), "\(name)")
        }
        // Another program says something else, and nobody has to wait for that.
        let other = try TestFTPServer(data: console("other"), .init(hello: "SSH-2.0"))
        defer { other.stop() }
        var patient = try sender(other)
        patient.firstWait = 60
        let start = ContinuousClock.now
        var found: SendProblem?
        do { try await patient.send(update, appID: appID) { _, _ in } } catch { found = error as? SendProblem }
        #expect(found == .nothingListening)
        #expect(ContinuousClock.now - start < .seconds(10))
        #expect([SendProblem.noAnswer, .notAllowed].allSatisfy { $0.text.contains("System Settings > Privacy & Security > Local Network") })
    }

    @Test func cancelStopsAtOnce() async throws {
        let data = try console("data"), update = try update(2), server = try TestFTPServer(data: data, .init(silentAt: "RNFR"))
        defer { server.stop() }
        var slow = try sender(server)
        slow.answerWait = 60
        let task = Task { [slow] in try await slow.send(update, appID: appID) { _, _ in } }
        while !server.commands.contains(where: { $0.hasPrefix("RNFR") }) { try await Task.sleep(for: .milliseconds(20)) }
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(5) && runs(data) == nil)
    }

    /// People send their logs along with a problem, so nothing about their network may be in them.
    @Test func neverLogsTheAddressOrTheLogin() async throws {
        let data = try console("data"), update = try update(2), login = try #require(ConsoleLogin(name: "private-name", password: "private-word")), habits = TestFTPServer.Habits(login: ("private-name", "private-word"))
        #expect(try await problem(data, habits, update, login: login) == nil)
        #expect(try await problem(data, .init(login: habits.login, cut: ("STOR", 1)), update, login: login) == .lost)
        let server = try TestFTPServer(data: data, habits), sender = try sender(server, login: login)
        server.stop()
        await #expect(throws: SendProblem.nothingListening) { try await sender.send(update, appID: appID) { _, _ in } }
        logger.info("Test", "\(sender) \(String(reflecting: sender)) \(sender.address) \(login)")
        logger.file.flush()
        let text = try String(contentsOf: logger.currentFile, encoding: .utf8) + logger.entries.map(\.message).joined()
        #expect(text.contains("Sending update 2") && text.contains("is on the PS5"))
        for secret in ["127.0.0.1", "\(server.port)", "private-name", "private-word"] { #expect(!text.contains(secret), "\(secret)") }
    }

    @Test func readsAddresses() {
        #expect(ConsoleAddress(" ftp://192.0.2.20:1337/ ")?.port == 1337 && ConsoleAddress("192.0.2.20")?.port == 2121 && ConsoleAddress("ps5.example", port: 21)?.host == "ps5.example" && ConsoleAddress("fe80::1")?.host == "fe80::1")
        for text in ["", "a b", "1.2.3.4\r\nDELE x", "1.2.3.4:0", "1.2.3.4:99999", "http://1.2.3.4", "1.2.3.4/x"] { #expect(ConsoleAddress(text) == nil, "\(text)") }
        #expect(ConsoleLogin(name: "a", password: "b\r\nDELE x") == nil && ConsoleLogin(name: "", password: "") == nil)
    }
}
