import Foundation
import os
import Testing
@testable import XRecomp360Core

/// What goes wrong outside the app: damaged copies, full or foreign disks, a lost connection, and work that was stopped in the middle.
@Suite struct ReliabilityTests {
    let sandbox: Sandbox
    init() throws { sandbox = try Sandbox() }

    private func title(_ work: () throws -> Void) -> String? {
        do { try work() } catch { return (error as? AppError)?.title }
        return nil
    }

    // MARK: Disc images

    @Test func findsADiscImageThatIsNotComplete() throws {
        let whole = TestImages.disc(["default.xex": Data(repeating: 1, count: 5_000), "last.bin": Data(repeating: 2, count: 50_000)])
        func check(_ data: Data) throws -> String? {
            let file = try sandbox.file("a.iso", data)
            return title { try DiscImageChecker.requireComplete(file) }
        }
        #expect(try check(whole) == nil)
        #expect(try check(whole.prefix(whole.count - 10_000)) == "The disc image is not complete")
        #expect(try check(whole.prefix(66_000)) == "The disc image is not complete", "Even the list is missing")
        var short = whole
        let head = try #require(whole.range(of: Data("MICROSOFT*XBOX*MEDIA".utf8))).lowerBound
        short.replaceSubrange(head + 24..<head + 28, with: Data([13, 0, 0, 0]))
        #expect(try check(short) == nil, "ReXGlue takes entries behind the end of the list")
        let list = try #require(whole.range(of: Data("default.xex".utf8))).lowerBound / 2048 * 2048
        for byte in [UInt8(0), 0xFF] {
            var damaged = whole
            damaged.replaceSubrange(list..<list + 2048, with: Data(repeating: byte, count: 2048))
            #expect(try check(damaged) == "The disc image is damaged")
        }
        #expect(title { try DiscImageChecker.requireComplete(sandbox.url("none.iso")) } == "The disc image could not be read")
    }

    @Test func pointsOutAProgramThatIsNone() throws {
        func warning(_ files: [String: Data]) throws -> String? { try DiscImageChecker.warning(sandbox.file("a.iso", TestImages.disc(files))) }
        let good = Data("XEX2 made up".utf8)
        #expect(try warning(["default.xex": good, "old.XEX": Data("XEX1".utf8), "level.bin": Data(count: 9_000)]) == nil)
        #expect(try warning(["default.xex": good, "part.xex": Data(count: 9_000)])?.contains("part.xex does not start") == true)
    }

    @Test func noticesAnotherFileInThePlaceOfADisc() throws {
        let output = PS5Output(Project(id: UUID(), displayName: "x", rexName: "x", details: "", origin: .created, folder: sandbox.root, rexProjectFolder: nil, gameSource: nil, entrypointPath: nil,
                                       outputFolder: try sandbox.folder("out"), sdkVersion: nil, sdkCommit: nil, createdAt: .now, updatedAt: .now))
        try sandbox.folder("out/ps5")
        let disc = try sandbox.file("2.iso", "one"), folder = output.app.appending(path: "disc2")
        #expect(output.isSameFile(disc, for: folder), "From an older version")
        output.setUnpacked(PS5Output.File(disc), for: folder)
        #expect(output.isSameFile(disc, for: folder))
        try FileManager.default.setAttributes([.modificationDate: Date.now - 86_400], ofItemAtPath: disc.path)
        #expect(!output.isSameFile(disc, for: folder), "An older file of the same size")
    }

    @Test(.timeLimit(.minutes(1))) func stopsTheLinuxSystemThatACrashedAppLeftOn() async throws {
        let kit = PS5Kit(backend: sandbox.url("backend"), toolchain: sandbox.url("tools")), files = FileManager.default
        for (name, text) in ["lima/bin/limactl": "echo Running", "vm.sh": "exit 0", "start.sh": "echo \"$1\" >> \"$(dirname \"$0\")/calls\""] {
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: try sandbox.file("tools/\(name)", "#!/bin/sh\n\(text)\n").path)
        }
        func stopped() async -> Bool {
            let recompiler = Recompiler(store: sandbox.store(), logger: AppLogger(folder: sandbox.url("logs")), tools: { ToolFinder() })
            await recompiler.stopLeftLinux(kit)
            await recompiler.cleaning?.value
            defer { try? files.removeItem(at: sandbox.url("tools/calls")) }
            return (try? String(contentsOf: sandbox.url("tools/calls"), encoding: .utf8)) == "stop\n"
        }
        // This process stands in for the Linux system.
        try sandbox.file("tools/home/ps5check/ha.pid", "\(getpid())")
        #expect(await !stopped(), "Somebody else started it")
        kit.markLinux()
        let mark = sandbox.url("tools/.started-by-app"), text = try String(contentsOf: mark, encoding: .utf8)
        #expect(await !stopped(), "The app that started it still runs")
        let crashed = text.replacing("\(getpid()) ", with: "99999999 ")
        try sandbox.file("tools/.started-by-app", crashed)
        #expect(await stopped() && !files.fileExists(atPath: mark.path))
        try sandbox.file("tools/.started-by-app", crashed + "1")
        #expect(await !stopped() && !files.fileExists(atPath: mark.path), "It was started again by somebody else since")
    }

    // MARK: Disks

    @Test func seesTheFreeSpaceOfAForeignDisk() async throws {
        let image = sandbox.url("disk.dmg"), place = try sandbox.folder("disk"), hdiutil = URL(filePath: "/usr/bin/hdiutil")
        func run(_ arguments: [String]) async throws -> Bool {
            try await ProcessRunner.capture(ToolCommand(hdiutil, arguments, folder: sandbox.root, environment: ToolFinder().environment)).result.succeeded
        }
        try #require(try await run(["create", "-quiet", "-size", "20m", "-fs", "ExFAT", "-volname", "XRTEST", image.path]))
        try #require(try await run(["attach", "-quiet", "-nobrowse", "-mountpoint", place.path, image.path]))
        let free = Recompiler.freeSpace(at: URL(filePath: place.path)), fits = title { try Recompiler.requireSpace(1 << 20, at: URL(filePath: place.path)) }
        let tooMuch = title { try Recompiler.requireSpace(1 << 30, at: URL(filePath: place.path)) }
        #expect(try await run(["detach", "-quiet", "-force", place.path]))
        #expect(free ?? 0 > 10 << 20 && fits == nil && tooMuch == "There is not enough free space")
    }

    @Test func saysWhatToDoAboutAFailureOutsideTheGame() {
        func title(_ kind: RunKind, _ text: String) -> String? { AutomaticPackager.knownCause(kind, text)?.title }
        #expect(title(.ps5Package, "[error] source staging failed (IOException: No space left on device : 'x')") == "The disk is full")
        #expect(title(.ps5Files, "Failed: cannot write 'o/data/level.bin' (code 13) (after 0.0s)") == "The game files could not be written")
        #expect(title(.ps5Files, "Failed: cannot read 'data\\level.bin' (code 12) (after 0.0s)") == "The game could not be read to its end")
        #expect(title(.ps5Build, "ninja: error: opening build log: Read-only file system") == "The Linux build system cannot write")
        #expect(title(.ps5Build, "a.cpp:3: no") == nil && title(.codegen, "cannot read 'x'") == nil)
    }

    // MARK: After a crash

    @Test func anOldProcessNumberIsNotARunningBuild() async throws {
        let me = getpid(), day = 86_400.0
        #expect(ProcessIdentity.isRunning(me, since: .now) && !ProcessIdentity.isRunning(me, since: .now - day), "This process did not run a day ago")
        #expect(ProcessIdentity.isRunning(1, since: .now), "Processes of other users count")
        #expect(!ProcessIdentity.isRunning(99_999_999, since: .now) && !ProcessIdentity.isRunning(0, since: .now))

        let kit = PS5Kit(backend: sandbox.url("backend"), toolchain: sandbox.url("tools")), files = FileManager.default
        let old = try sandbox.folder("tools/shared/ps5-game-\(me)")
        #expect(await kit.isUsedByAnotherBuild)
        kit.removeOldInput()
        #expect(files.fileExists(atPath: old.path), "A build that runs keeps its input")
        try files.setAttributes([.creationDate: Date.now - day], ofItemAtPath: old.path)
        for name in ["ps5-graphics-99999999", "own-99999999", "setup"] { try sandbox.folder("tools/shared/\(name)") }
        #expect(await !kit.isUsedByAnotherBuild, "Another program has the number now")
        kit.removeOldInput()
        #expect(try files.contentsOfDirectory(atPath: sandbox.url("tools/shared").path).sorted() == ["own-99999999", "setup"])

        let mark = try sandbox.file("tools/home/ps5check/ha.pid", "\(me)\n")
        kit.forgetEndedLinux()
        #expect(files.fileExists(atPath: mark.path))
        try files.setAttributes([.modificationDate: Date.now - day], ofItemAtPath: mark.path)
        kit.forgetEndedLinux()
        #expect(!files.fileExists(atPath: mark.path))
    }

    /// The real script, with a stand-in for Linux.
    @Test func aBuildNeverLeavesHalfAProgram() async throws {
        let project = try sandbox.folder("a project"), app = project.appending(path: "ps5/PPSA90001")
        try sandbox.file("a project/generated/default/sources.cmake", "")
        try sandbox.file("a project/ps5/PPSA90001/game/default.xex", "XEX2")
        try sandbox.file("a project/ps5/PPSA90001/eboot.bin", "old")
        let linux = try sandbox.file("tools/vm.sh", """
            #!/bin/sh
            case "$*" in *rexglue/build.sh*) ;; *) exit 0 ;; esac
            O=$(echo "$(dirname "$0")"/shared/ps5-game-*)/out/PPSA90001; mkdir -p "$O/sce_sys" "$O/sce_module"; echo x > "$O/sce_sys/param.json"; echo x > "$O/sce_module/libc.prx"; echo x > "$O/names.bin"
            printf "$PROGRAM" > "$O/eboot.bin"
            """)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: linux.path)
        try sandbox.folder("tools/shared")
        func build(_ program: String) async throws -> ProcessResult {
            let environment = ToolFinder().environment.merging(["PS5_CHECK": sandbox.url("tools").path, "PROGRAM": program]) { $1 }
            return try await ProcessRunner.capture(ToolCommand(LiveSDK.repository.appending(path: "xrecomp360-ps5-runtime/rexglue/build-game.sh"), [project.path, "game", "PPSA90001", "A title"], folder: sandbox.root, environment: environment)).result
        }
        func files() throws -> [String] { try FileManager.default.subpathsOfDirectory(atPath: app.path).sorted() }
        #expect(try await !build("").succeeded)
        #expect(try String(contentsOf: app.appending(path: "eboot.bin"), encoding: .utf8) == "old", "The program from before stays whole")
        #expect(try await build("new").succeeded)
        #expect(try String(contentsOf: app.appending(path: "eboot.bin"), encoding: .utf8) == "new")
        #expect(try files() == ["eboot.bin", "game", "game/default.xex", "names.bin", "sce_module", "sce_module/libc.prx", "sce_sys", "sce_sys/param.json"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: sandbox.url("tools/shared").path).isEmpty)
    }

    @Test func givesEachGameItsOwnAppID() async throws {
        let first = UUID(), other = UUID()
        try #require(PS5Output.standardAppID(first) != PS5Output.standardAppID(other))
        var next = [first, first, other]
        #expect(ProjectStore.freeID(taken: [PS5Output.standardAppID(first)]) { next.removeFirst() } == other)
        let store = sandbox.store()
        for number in 1...3 { _ = try await store.create(sandbox.draft("Game \(number)", folder: "projects/\(number)")) }
        #expect(try await store.list().count == 3)
    }

    /// The name in game.log must tell two games apart, and must not be that of somebody's folder.
    @Test func theLogNamesTheGameAndNoFolder() {
        func project(_ name: String, _ kind: GameSourceKind, _ path: String, title: String? = nil) -> Project {
            var project = Project(id: UUID(), displayName: name, rexName: "x", details: "", origin: .created, folder: sandbox.root, rexProjectFolder: nil,
                                  gameSource: GameSource(kind: kind, url: URL(filePath: path)), entrypointPath: "default.xex", outputFolder: sandbox.root,
                                  sdkVersion: nil, sdkCommit: nil, createdAt: .now, updatedAt: .now)
            project.ps5Title = title
            return project
        }
        let long = "Example Game - Part Two", image = project(long, .discImage, "/x/Example Game - Part Two (USA).iso")
        #expect(ProjectNaming.titleForLog(image, gameTitle: "Example") == long)
        let folder = project("Bobs games", .folder, "/x/Bobs_games")
        #expect(ProjectNaming.titleForLog(folder, gameTitle: "Example") == "Example")
        #expect(ProjectNaming.titleForLog(folder, gameTitle: nil).isEmpty)
        #expect(ProjectNaming.titleForLog(project("Bobs games", .folder, "/x/Bobs_games", title: long), gameTitle: "Example") == long)
    }

    private func appID(_ project: Project) -> String { PS5Output(project).appID }

    @Test func aGameKeepsItsAppIDWithoutItsProject() async throws {
        let store = sandbox.store(), game = try sandbox.game()
        let first = try await store.create(sandbox.draft(folder: "projects/1", game: game))
        #expect(first.ps5AppID == nil && appID(first) == PS5Output.standardAppID(first.id), "A new game gets an id as before")
        let twice = try await store.create(sandbox.draft(folder: "projects/2", game: game))
        #expect(appID(twice) != appID(first), "Somebody wants the game twice")
        try await store.removeFromLibrary(twice.id)

        try await store.removeFromLibrary(first.id)
        let again = try await store.create(sandbox.draft(folder: "projects/3", game: game))
        #expect(appID(again) == appID(first) && again.id != first.id, "The one that was used last")
        let other = try await store.create(sandbox.draft("Other", folder: "projects/4", game: try sandbox.game("other", content: "another")))
        #expect(![appID(first), appID(twice)].contains(appID(other)))

        // The disk with the project is gone.
        try FileManager.default.moveItem(at: again.folder, to: sandbox.url("away"))
        let without = try await store.create(sandbox.draft(folder: "projects/5", game: game))
        #expect(appID(without) == appID(first))
        #expect(try await store.load(other.id).ps5AppID == other.ps5AppID)
    }

    @Test func aDiscImageIsRecognisedByWhatItSays() async throws {
        let store = sandbox.store(), a = try sandbox.file("a.iso", TestImages.disc(["default.xex": Data("XEX2a".utf8)]))
        func create(_ url: URL, _ number: Int, _ game: String?) async throws -> Project {
            var draft = sandbox.draft(folder: "projects/\(number)")
            draft.gameSource = GameSource(kind: .discImage, url: url)
            draft.entrypointPath = "default.xex"
            draft.disc = game.map { GameDisc(url: url, game: $0, program: "p") }
            return try await store.create(draft)
        }
        // A project from an older version: the app has not read its game since.
        let old = try await create(a, 1, nil)
        try await store.removeFromLibrary(old.id)
        let same = try await create(a, 2, "G 1")
        #expect(appID(same) == appID(old), "The same unchanged file")
        try await store.removeFromLibrary(same.id)

        let moved = sandbox.url("b.iso")
        try FileManager.default.moveItem(at: a, to: moved)
        let renamed = try await create(moved, 3, "G 1")
        #expect(appID(renamed) == appID(old), "The disc says the same")
        try await store.removeFromLibrary(renamed.id)
        #expect(appID(try await create(moved, 4, "H 1")) != appID(old), "Another game under the same file name")
        try await store.rememberGame(GameDisc(url: moved, game: "K 1", program: "p"), for: try await create(moved, 5, "K 1").id)
    }

    // MARK: Connection

    /// A server that ends the connection in the middle, the first two times.
    @Test(.timeLimit(.minutes(1))) func aDownloadGoesOnAfterTheConnectionBroke() async throws {
        let server = try sandbox.file("server.py", """
            import http.server, sys
            data, count = bytes(range(256)) * 8192, 0
            class Handler(http.server.BaseHTTPRequestHandler):
                protocol_version = "HTTP/1.1"
                def log_message(self, *a): pass
                def do_GET(self):
                    global count
                    count += 1
                    start = int((self.headers.get("Range") or "bytes=0-")[6:].split("-")[0])
                    print("request", start, flush=True)
                    self.send_response(206 if start else 200)
                    if start: self.send_header("Content-Range", f"bytes {start}-{len(data) - 1}/{len(data)}")
                    for name, value in {"Content-Length": len(data) - start, "Accept-Ranges": "bytes", "ETag": '"a"', "Last-Modified": "Thu, 01 Jan 2026 00:00:00 GMT"}.items(): self.send_header(name, str(value))
                    self.end_headers()
                    self.wfile.write(data[start:start + 700000] if count < 3 else data[start:])
                    self.close_connection = True
            server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
            print("port", server.server_port, flush=True)
            server.serve_forever()
            """)
        let lines = OSAllocatedUnfairLock<[String]>(initialState: [])
        let command = ToolCommand(URL(filePath: "/usr/bin/python3"), ["-I", server.path], folder: sandbox.root, environment: ToolFinder().environment)
        let running = Task { try await ProcessRunner.run(command, grace: 1) { line in lines.withLock { $0.append(line.text) } } }
        defer { running.cancel() }
        var port: String?
        while port == nil {
            port = lines.withLock { $0.first { $0.hasPrefix("port ") } }.map { String($0.dropFirst(5)) }
            try await Task.sleep(for: .milliseconds(20))
        }
        let url = try #require(URL(string: "http://127.0.0.1:\(port!)/file.bin")), target = sandbox.url("file.bin")
        try await FileDownloader.download(url, to: target, pauses: [.milliseconds(50)]) { _ in }
        #expect(try Data(contentsOf: target) == Data((0..<8192).flatMap { _ in UInt8.min...UInt8.max }))
        let requests = lines.withLock { $0.filter { $0.hasPrefix("request") } }
        #expect(requests.count == 3 && requests.last != "request 0", "It goes on where it was: \(requests)")

        let nobody = try #require(URL(string: "http://127.0.0.1:1/file.bin")), clock = ContinuousClock(), start = clock.now
        await #expect(throws: AppError.self) { try await FileDownloader.download(nobody, to: sandbox.url("none"), pauses: [.seconds(20)]) { _ in } }
        #expect(clock.now - start < .seconds(10), "Without any connection it says so at once")
    }

    /// The function of `linux.sh` that the downloads inside Linux use.
    @Test func triesDownloadsInLinuxAgain() async throws {
        let script = AppData.folder.appending(path: "ps5-setup/linux.sh").path
        func run(_ failures: Int) async throws -> (Bool, String) {
            let text = "eval \"$(sed -n '/^again()/,/^}/p' \"$1\")\"; n=0; get() { n=$((n + 1)); echo \"try $n\"; [ $n -gt \(failures) ]; }; set -e; PAUSES='0 0 0'; again get; echo done"
            let (result, output, _) = try await ProcessRunner.capture(ToolCommand(URL(filePath: "/bin/bash"), ["-c", text, "x", script], folder: sandbox.root, environment: ToolFinder().environment))
            return (result.succeeded, output)
        }
        #expect(try await run(0) == (true, "try 1\ndone"))
        let (worked, output) = try await run(2)
        #expect(worked && output.hasSuffix("try 3\ndone"))
        #expect(try await !run(9).0)
    }
}
