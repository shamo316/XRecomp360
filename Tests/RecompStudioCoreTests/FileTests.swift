import Foundation
import Testing
@testable import RecompStudioCore

@Suite struct FileTests {
    let sandbox: Sandbox
    init() throws { sandbox = try Sandbox() }

    @Test func detectsNestedFoldersBothWays() throws {
        let game = try sandbox.folder("game")
        #expect(throws: AppError.self) { try PathValidator.checkSeparate(sandbox.url("game/project"), role: "project folder", from: game) }
        #expect(throws: AppError.self) { try PathValidator.checkSeparate(sandbox.root, role: "project folder", from: game) }
        #expect(throws: AppError.self) { try PathValidator.checkSeparate(game, role: "project folder", from: game) }
        try PathValidator.checkSeparate(sandbox.url("game-project"), role: "project folder", from: game)
    }

    @Test func seesThroughSymbolicLinksAndLetterCase() throws {
        let game = try sandbox.folder("game")
        let link = sandbox.url("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: game)
        #expect(PathValidator.contains(game, link.appending(path: "new/folder")))
        #expect(PathValidator.contains(link, game.appending(path: "x")))
        #expect(PathValidator.contains(game, sandbox.url("GAME/project")))
    }

    @Test func requiresEmptyOrNewFolder() throws {
        try PathValidator.checkEmptyOrNew(sandbox.url("missing"), role: "project folder")
        try PathValidator.checkEmptyOrNew(sandbox.folder("empty"), role: "project folder")
        try sandbox.file("full/a.txt", "a")
        #expect(throws: AppError.self) { try PathValidator.checkEmptyOrNew(sandbox.url("full"), role: "project folder") }
        #expect(throws: AppError.self) { try PathValidator.checkEmptyOrNew(sandbox.url("full/a.txt"), role: "project folder") }
    }

    @Test func calculatesKnownChecksums() async throws {
        let abc = try await FileFingerprinter.fingerprint(sandbox.file("abc", "abc"))
        #expect(abc.sha256 == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(abc.byteCount == 3)
        // One million "a" is a published SHA-256 test value. Ten bytes more than a chunk crosses the boundary.
        let million = try await FileFingerprinter.fingerprint(sandbox.file("m", Data(repeating: 0x61, count: 1_000_000)))
        #expect(million.sha256 == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
        let size = FileFingerprinter.chunkSize + 10
        #expect(try await FileFingerprinter.fingerprint(sandbox.file("c", Data(count: size))).byteCount == Int64(size))
    }

    @Test func cancellingStopsTheChecksum() async throws {
        let url = try sandbox.file("big", Data(count: FileFingerprinter.chunkSize * 64))
        let (progress, continuation) = AsyncStream<HashProgress>.makeStream()
        let task = Task { try await FileFingerprinter.fingerprint(url) { continuation.yield($0) } }
        for await _ in progress { break }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func checksTheFirstBytes() throws {
        try ExecutableChecker.check(sandbox.file("good.xex", "XEX2 made up"))
        try ExecutableChecker.check(sandbox.file("old.xex", "XEX1 made up"))
        let xbox = #expect(throws: AppError.self) { try ExecutableChecker.check(sandbox.file("default.xbe", "XBEH")) }
        #expect(xbox?.title.contains("original Xbox") == true)
        for (name, content, expected) in [("mz", "MZ..", "4D 5A 2E 2E (“MZ..”)"), ("empty", "", "the file is empty"), ("short", "XE", "58 45")] {
            let url = try sandbox.file(name, content)
            let error = #expect(throws: AppError.self) { try ExecutableChecker.check(url) }
            #expect(error?.explanation.contains(expected) == true)
        }
        #expect(throws: AppError.self) { try ExecutableChecker.check(sandbox.root) }
        #expect(throws: AppError.self) { try ExecutableChecker.check(sandbox.url("missing")) }
    }

    @Test func findsDefaultExecutableInAnyCase() throws {
        try sandbox.file("game/Default.XEX", "XEX2")
        #expect(ExecutableChecker.defaultExecutable(in: sandbox.url("game"))?.lastPathComponent == "Default.XEX")
        #expect(ExecutableChecker.defaultExecutable(in: sandbox.root) == nil)
    }

    @Test(arguments: [
        ("Sky Rider - The Last Flight", "skyrider"), ("Star Garden 3", "stargarden3"), ("Well-Known", "wellknown"),
        ("99 Towers - Gold", "game_99towers"), ("2048", "game_2048"), ("例のゲーム", ""), ("", ""), ("_test", "game_test"), ("___", ""),
    ])
    func suggestsNames(name: String, expected: String) {
        let suggestion = ProjectNaming.suggestedRexName(for: name)
        #expect(suggestion == expected)
        #expect(suggestion.isEmpty || ProjectNaming.isValidRexName(suggestion))
    }

    @Test(arguments: [
        ("Tom Clancy's Splinter Cell - Blacklist (USA, Europe) (En,Fr,Es,Nl,Sv,No,Da) (Disc 1) (Campaign Part 1 & Multiplayer)", "Tom Clancy's Splinter Cell - Blacklist"),
        ("Silent Valley - Rainfall (USA, Europe) (En,Fr,De,Es,It,Pt)", "Silent Valley - Rainfall"), ("Star Garden 3 [!] (Disc 1)", "Star Garden 3"), ("Star_Garden_3", "Star Garden 3"),
        ("Garden, The - Part Two (Japan)", "The Garden - Part Two"), ("Rain® Valley™", "Rain Valley"), ("Dr. Rain's Valley", "Dr. Rain's Valley"), ("例のゲーム (Japan)", "例のゲーム"),
        ("Rain, Snow", "Rain, Snow"), ("(USA)", nil), ("", nil),
    ] as [(String, String?)])
    func tidiesNames(name: String, expected: String?) { #expect(ProjectNaming.tidied(name) == expected) }

    @Test func namesAProjectAfterItsGame() {
        func name(_ file: String, _ kind: GameSourceKind = .discImage, title: String? = "Valley: SE") -> String { ProjectNaming.name(of: GameSource(kind: kind, url: URL(filePath: "/games/\(file)")), title: title) }
        #expect(name("Silent Valley (USA).iso") == "Silent Valley")
        #expect(name("Silent Valley (USA).xiso.ISO") == "Silent Valley")
        #expect(name("Mr. Valley", .folder) == "Mr. Valley", "A folder has no file name ending")
        #expect(name("game.iso") == "Valley: SE" && name("Disc1.iso") == "Valley: SE" && name("SV.iso") == "Valley: SE")
        #expect(name("5A4B3C2D1E0F5A4B3C2D", .package) == "Valley: SE")
        #expect(name("game.iso", title: nil) == "game" && name("(USA).iso", title: nil) == "(USA)")
    }

    @Test func detectsFoldersAndPackages() throws {
        #expect(try GameSourceDetector.detect(sandbox.folder("game")).kind == .folder)
        for magic in ["CON ", "LIVE", "PIRS"] {
            #expect(try GameSourceDetector.detect(sandbox.file("package", magic + "made up")).kind == .package)
        }
    }

    @Test(arguments: [0x10000, 0x1FB20, 0x30600, 0x2090000, 0xFDA0000] as [UInt64])
    func detectsDiscImages(position: UInt64) throws {
        let url = try sandbox.file("disc.iso", "")
        let handle = try FileHandle(forWritingTo: url)
        try handle.seek(toOffset: position)
        try handle.write(contentsOf: Data("MICROSOFT*XBOX*MEDIA".utf8))
        try handle.close()
        #expect(try GameSourceDetector.detect(url).kind == .discImage)
    }

    @Test func explainsUnknownSources() throws {
        let unknown = #expect(throws: AppError.self) { try GameSourceDetector.detect(sandbox.file("a.zip", "PK..")) }
        #expect(unknown?.explanation.contains("50 4B 2E 2E") == true)
        let executable = #expect(throws: AppError.self) { try GameSourceDetector.detect(sandbox.file("default.xex", "XEX2")) }
        #expect(executable?.suggestion == "Choose the folder that contains it.")
        #expect(throws: AppError.self) { try GameSourceDetector.detect(sandbox.url("missing")) }
    }

    @Test func timestampsSurviveStorage() throws {
        for step in 0..<5_000 {
            let date = Date(timeIntervalSince1970: 1_798_000_000 + Double(step) * 0.7213)
            let once = try #require(Timestamp.date(from: Timestamp.string(from: date)))
            #expect(Timestamp.string(from: once) == Timestamp.string(from: date))
            #expect(abs(once.timeIntervalSince(date)) < 0.001)
        }
    }

    @Test func findsRelativePaths() throws {
        let game = try sandbox.folder("game")
        #expect(PathValidator.relativePath(of: game.appending(path: "bin/a.xex"), in: game) == "bin/a.xex")
        #expect(PathValidator.relativePath(of: sandbox.url("game2/a.xex"), in: game) == nil)
        #expect(PathValidator.relativePath(of: game.appending(path: "../a.xex"), in: game) == nil)
        try FileManager.default.createSymbolicLink(at: sandbox.url("link"), withDestinationURL: game)
        #expect(PathValidator.relativePath(of: sandbox.url("link/a.xex"), in: game) == "a.xex")
    }

    /// The app is for any Xbox 360 game, so knowledge about one game must not enter its code.
    @Test func appCodeNamesNoGame() throws {
        let source = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../RecompStudio").standardizedFileURL
        let patterns = [#"\bn3\b"#, "ninety", "max payne", "0x[0-9A-Fa-f]{8}", "\\b[0-9A-Fa-f]{64}\\b", "4D5307"]
        let files = try FileManager.default.subpathsOfDirectory(atPath: source.path).filter { $0.hasSuffix(".swift") }
        #expect(files.count > 20)
        for file in files {
            let text = try String(contentsOf: source.appending(path: file), encoding: .utf8)
            // The two catalogs hold the published checksums of the downloads.
            for pattern in patterns where !((file.hasSuffix("SDKCatalog.swift") || file.hasSuffix("PS5SetupCatalog.swift")) && pattern.contains("{64}")) {
                #expect(text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) == nil, "\(file) matches \(pattern)")
            }
        }
    }

    @Test func logsToMemoryAndFile() throws {
        let logger = AppLogger(folder: sandbox.url("logs"), minimumLevel: .info)
        logger.debug("Test", "hidden")
        logger.warning("Test", "two\nlines")
        #expect(logger.entries.map(\.message) == ["two\nlines"])
        #expect(logger.file.flush() == nil)
        let text = try String(contentsOf: logger.currentFile, encoding: .utf8)
        #expect(text.hasSuffix("WARNING [Test] two\\nlines\n"))
    }

    @Test func keepsFourteenLogFilesAndLeavesOthers() throws {
        for day in 1...20 { try sandbox.file(String(format: "logs/RecompStudio-2020-01-%02d.log", day), "old") }
        try sandbox.file("logs/notes.txt", "mine")
        let logger = AppLogger(folder: sandbox.url("logs"))
        logger.info("Test", "new")
        logger.file.flush()
        let names = try FileManager.default.contentsOfDirectory(atPath: sandbox.url("logs").path)
        #expect(names.filter { $0.hasSuffix(".log") }.count == 14)
        #expect(names.contains("notes.txt"))
        #expect(names.contains(logger.currentFile.lastPathComponent))
    }

    @Test func keepsTheLatestEntriesInMemory() {
        let logger = AppLogger(folder: sandbox.url("logs"))
        for number in 1...6_000 { logger.info("Test", "\(number)") }
        #expect(logger.entries.count == AppLogger.memoryLimit)
        #expect(logger.entries.last?.message == "6000")
    }
}
