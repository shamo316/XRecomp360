import Foundation

/// A small FTP program on this Mac, with the habits of the ones on the console. It only listens on 127.0.0.1, and `/data` is a folder of the test.
final class TestFTPServer: @unchecked Sendable {
    struct Habits {
        /// Like NASPkg, sizes of programs are those of the decrypted file.
        var showsDecryptedSizes = true
        var hasEPSV = true
        var login: (name: String, password: String)?
        /// Ends every connection when this command comes for the time given.
        var cut: (command: String, time: Int)?
        /// Ends every connection after so many bytes of files.
        var cutAfterBytes: Int?
        /// The storage is full after so many bytes.
        var room: Int?
        var refuses: Set<String> = []
        /// Takes the command and never answers.
        var silentAt: String?
        var hello = "220 Ready"
        /// Only the first connections are ended at `cut`, `cutAfterBytes` or `silentAt`.
        var badConnections = Int.max
        /// The permissions that a new file gets.
        var newFiles: mode_t = 0o666
        /// Knows MLST, like NASPkg. Others show permissions only in LIST.
        var hasMLST = true
        /// The bad connections end before the greeting.
        var closesAtOnce = false
        /// Stands still for so many seconds after the last byte of a program.
        var storing = 0.0
    }

    let port: Int
    private let data: URL, habits: Habits, listener: Int32
    private let lock = NSLock(), ended = DispatchSemaphore(value: 0)
    private var all: [String] = [], open: Set<Int32> = [], received = 0, isStopped = false, connections = 0

    /// Every command that came, passwords too.
    var commands: [String] { lock.withLock { all } }

    init(data: URL, _ habits: Habits = Habits()) throws {
        (self.data, self.habits) = (data, habits)
        (listener, port) = try Self.listen()
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        Thread.detachNewThread { [self] in
            // This thread closes the socket itself. Closed by another one, its number could already belong to the next server.
            while !lock.withLock({ isStopped }) {
                var waiting = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
                guard poll(&waiting, 1, 10) > 0 else { continue }
                let client = accept(listener, nil, nil)
                guard client >= 0 else { continue }
                track(client)
                Thread.detachNewThread { [self] in serve(client) }
            }
            Darwin.close(listener)
            ended.signal()
        }
    }

    func stop() {
        lock.withLock { isStopped = true }
        ended.wait()
        cutAll()
    }

    private static func listen() throws -> (Int32, Int) {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in(), length = socklen_t(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, length) == 0 && Darwin.listen(socket, 8) == 0 && getsockname(socket, $0, &length) == 0 }
        }
        guard result else { throw POSIXError(.EADDRINUSE) }
        return (socket, Int(UInt16(bigEndian: address.sin_port)))
    }

    private func track(_ socket: Int32) {
        var on: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = lock.withLock { open.insert(socket) }
    }

    private func end(_ socket: Int32) {
        if lock.withLock({ open.remove(socket) }) != nil { Darwin.close(socket) }
    }

    /// The threads that use the connections close them.
    private func cutAll() { lock.withLock { open.forEach { shutdown($0, SHUT_RDWR) } } }

    private func file(_ path: Substring) -> URL { data.appending(path: path.replacingOccurrences(of: "/data", with: "", options: .anchored)) }

    private func serve(_ client: Int32) {
        defer { end(client) }
        func say(_ text: String) { _ = (text + "\r\n").withCString { write(client, $0, strlen($0)) } }
        var buffer = "", passive: Int32 = -1, renamed: URL?, name = "", isIn = false, counts: [String: Int] = [:]
        let files = FileManager.default, isBad = lock.withLock { connections += 1; return connections <= habits.badConnections }
        defer { if passive >= 0 { Darwin.close(passive) } }
        if isBad, habits.closesAtOnce { return }
        say(habits.hello)
        while true {
            while !buffer.contains("\r\n") {
                var bytes = [UInt8](repeating: 0, count: 4096)
                let count = read(client, &bytes, bytes.count)
                guard count > 0 else { return }
                buffer += String(decoding: bytes[..<count], as: UTF8.self)
            }
            let end = buffer.range(of: "\r\n")!, line = String(buffer[..<end.lowerBound])
            buffer = String(buffer[end.upperBound...])
            lock.withLock { all.append(line) }
            let command = String(line.prefix { $0 != " " }), argument = line.dropFirst(command.count + 1)
            counts[command, default: 0] += 1
            if isBad, let cut = habits.cut, cut.command == command, cut.time == counts[command] {
                cutAll()
                return
            }
            if isBad, habits.silentAt == command { continue }
            if habits.refuses.contains(command) {
                say("550 No")
                continue
            }
            switch command {
            case "USER":
                name = String(argument)
                isIn = habits.login == nil
                say(isIn ? "230 No password needed" : name == "anonymous" ? "530 No anonymous users" : "331 Password")
            case "PASS":
                isIn = habits.login.map { $0.name == name && $0.password == argument } ?? true
                say(isIn ? "230-Hello\r\n and\r\n230 Welcome" : "530 Wrong")
            case _ where !isIn: say("530 Log in first")
            case "TYPE": say("200 Binary")
            case "MKD": say(mkdir(file(argument).path, 0o777) == 0 ? "257 Made" : "550 Exists")
            case "CWD":
                var isFolder: ObjCBool = false
                say(files.fileExists(atPath: file(argument).path, isDirectory: &isFolder) && isFolder.boolValue ? "250 Here" : "550 No such folder")
            case "EPSV" where !habits.hasEPSV: say("500 Unknown")
            case "EPSV", "PASV":
                if passive >= 0 { Darwin.close(passive) }
                guard let (socket, port) = try? Self.listen() else { return }
                passive = socket
                // Some programs name another address here. Nobody may connect to it.
                say(command == "EPSV" ? "229 Extended (|||\(port)|)" : "227 Passive (192,0,2,1,\(port / 256),\(port % 256))")
            case "STOR", "LIST":
                guard passive >= 0 else { say("425 No connection"); continue }
                if command == "STOR", let room = habits.room, room == 0 { say("452 Full"); continue }
                say("150 Go")
                let line = accept(passive, nil, nil)
                Darwin.close(passive)
                passive = -1
                track(line)
                // Only once: the system gives the number to the next connection.
                var isOpen = true
                func finish() {
                    if isOpen { self.end(line) }
                    isOpen = false
                }
                defer { finish() }
                if command == "LIST" {
                    var about = stat()
                    if stat(file(argument).path, &about) == 0, about.st_mode & S_IFMT == S_IFREG {
                        let mode = about.st_mode, rights = zip("rwxrwxrwx", (0..<9).map { mode & (0o400 >> $0) != 0 }).map { $1 ? String($0) : "-" }.joined()
                        _ = "-\(rights) 1 ps5 ps5 5 Jan 01 00:00 \(argument)\r\n".withCString { write(line, $0, strlen($0)) }
                        finish()
                        say("226 Done")
                        continue
                    }
                    let names = (try? files.contentsOfDirectory(atPath: file(argument).path).sorted()) ?? []
                    let text = names.map { "drwxrwxrwx 1 ps5 ps5 \(String(repeating: " ", count: 10))0 Jan 01 00:00 \($0)\r\n" }.joined()
                    _ = text.withCString { write(line, $0, strlen($0)) }
                    finish()
                    say("226 Done")
                    continue
                }
                let target = file(argument)
                guard files.createFile(atPath: target.path, contents: nil), let output = try? FileHandle(forWritingTo: target) else { say("550 No"); continue }
                chmod(target.path, habits.newFiles)
                var bytes = [UInt8](repeating: 0, count: 1 << 16), isFull = false
                while case let count = read(line, &bytes, bytes.count), count > 0 {
                    received += count
                    try? output.write(contentsOf: Data(bytes[..<count]))
                    if let room = habits.room, received > room { isFull = true; break }
                    if isBad, let limit = habits.cutAfterBytes, received > limit {
                        try? output.close()
                        cutAll()
                        return
                    }
                }
                try? output.close()
                finish()
                if habits.storing > 0, argument.contains(".prx") { Thread.sleep(forTimeInterval: habits.storing) }
                say(isFull ? "452 Full" : "226 Done")
            case "SIZE":
                let size = (try? files.attributesOfItem(atPath: file(argument).path))?[.size] as? Int
                say(size.map { "213 \(habits.showsDecryptedSizes && argument.contains(".prx") ? $0 * 2 + 77 : $0)" } ?? "550 No file")
            case "MLST" where habits.hasMLST:
                var about = stat()
                guard stat(file(argument).path, &about) == 0 else { say("550 No file"); continue }
                say("250-Listing\r\n type=file;size=5;UNIX.mode=0\(String(about.st_mode & 0o7777, radix: 8)); \(argument)\r\n250 End")
            case "RNFR":
                renamed = file(argument)
                say(files.fileExists(atPath: renamed!.path) ? "350 To what" : "550 No file")
            case "RNTO": say(renamed.map { rename($0.path, file(argument).path) == 0 } == true ? "250 Renamed" : "550 No")
            case "SITE":
                let parts = argument.split(separator: " ")
                say(parts.count == 3 && parts[0] == "CHMOD" && chmod(file(parts[2]).path, mode_t(parts[1], radix: 8) ?? 0) == 0 ? "200 Set" : "550 No")
            case "DELE": say(unlink(file(argument).path) == 0 ? "250 Deleted" : "550 No file")
            case "RMD": say(rmdir(file(argument).path) == 0 ? "250 Removed" : "550 Not empty")
            case "QUIT":
                say("221 Bye")
                return
            default: say("502 Unknown")
            }
        }
    }
}
