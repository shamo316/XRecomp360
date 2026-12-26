import Foundation
import Testing
@testable import RecompStudioCore

@Suite struct SDKManagerTests {
    let sandbox: Sandbox
    init() throws { sandbox = try Sandbox() }

    private func manager() -> SDKManager {
        SDKManager(libraryURL: sandbox.url("support/library.sqlite"), sdkFolder: sandbox.url("support/SDKs"), packages: sandbox.root, logger: AppLogger(folder: sandbox.url("logs")),
                   tools: { ToolFinder() }, registry: sandbox.url("registry"))
    }

    /// Looks like an SDK, but its tool only prints a version.
    @discardableResult
    private func fakeSDK(_ path: String, version: String = "0.16.0", script: String? = nil) throws -> URL {
        let tool = try sandbox.file("\(path)/bin/rexglue", "#!/bin/sh\n\(script ?? "echo \(version); echo A licence line")\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        try sandbox.file("\(path)/lib/cmake/rexglue/rexglueConfig.cmake", "")
        return sandbox.url(path)
    }

    /// A release whose package is a local file.
    private func release(_ package: URL, sha256: String) -> SDKCatalog.Release {
        SDKCatalog.Release(version: "0.16.0", commit: String(repeating: "a", count: 40), packageName: package.lastPathComponent, packageBytes: 0, packageSHA256: sha256,
                           packageRoot: "mac-arm64", sourceURL: package, sourceTag: "v0.16.0")
    }

    @Test func addsAFolderAndKeepsIt() async throws {
        try fakeSDK("pack/\(SDKCatalog.preset)")
        let sdk = try await manager().add(folder: sandbox.url("pack"))
        #expect(sdk.version == "0.16.0" && sdk.commit == nil && sdk.kind == .chosenFolder)
        let again = manager()
        #expect(try await again.installed() == [sdk])
        try await again.add(folder: sdk.folder)
        #expect(try await again.installed().count == 1)
        let id = try #require(try await again.installed().first?.id)
        try await again.remove(id)
        #expect(try await again.installed().isEmpty)
        #expect(FileManager.default.fileExists(atPath: sdk.tool.path))
    }

    @Test func refusesOtherFoldersAndBrokenTools() async throws {
        try sandbox.folder("empty")
        try fakeSDK("broken", script: "echo dyld: missing >&2; exit 6")
        let manager = manager()
        await #expect { try await manager.add(folder: sandbox.url("empty")) } throws: { ($0 as? AppError)?.title == "This is not a ReXGlue SDK" }
        await #expect { try await manager.add(folder: sandbox.url("broken")) } throws: { ($0 as? AppError)?.details?.contains("dyld: missing") == true }
        #expect(try await manager.installed().isEmpty)
    }

    @Test func offersRegisteredSDKsOnly() async throws {
        let sdk = try fakeSDK("elsewhere")
        try sandbox.file("registry/abc", sdk.path + "\n")
        try sandbox.file("registry/def", "/no/such/folder\n")
        let manager = manager()
        #expect(try await manager.found().map(\.path) == [sdk.path])
        #expect(try await manager.resolve(version: nil, commit: nil) == .noneInstalled)
        try await manager.add(folder: sdk)
        #expect(try await manager.found().isEmpty)
    }

    @Test func keepsAProjectOnItsVersion() async throws {
        let manager = manager()
        let old = try await manager.add(folder: fakeSDK("old", version: "0.14.0"))
        let new = try await manager.add(folder: fakeSDK("new"))
        #expect(try await manager.resolve(version: nil, commit: nil) == .ready(new))
        #expect(try await manager.resolve(version: "0.14.0", commit: nil) == .ready(old))
        #expect(try await manager.resolve(version: "0.13.0", commit: "c") == .pinnedMissing(version: "0.13.0", commit: "c", available: new))
    }

    @Test func installsAPackageOnlyWhenItsChecksumMatches() async throws {
        try fakeSDK("stage/mac-arm64")
        let zip = sandbox.url("package.zip")
        let result = try await ProcessRunner.run(ToolCommand(URL(filePath: "/usr/bin/ditto"), ["-c", "-k", "--keepParent", sandbox.url("stage/mac-arm64").path, zip.path], folder: sandbox.root, environment: [:])) { _ in }
        #expect(result.succeeded)
        let manager = manager()
        let bad = release(zip, sha256: String(repeating: "0", count: 64))
        await #expect { try await manager.installPackage(bad) { _ in } } throws: { ($0 as? AppError)?.title == "The ReXGlue package in the app is damaged" }
        #expect(try FileManager.default.contentsOfDirectory(atPath: sandbox.url("support/SDKs").path).isEmpty)
        #expect(try await manager.installed().isEmpty)

        let good = release(zip, sha256: try #require(try await FileFingerprinter.fingerprint(zip).sha256))
        let sdk = try await manager.installPackage(good) { _ in }
        #expect(sdk.kind == .prebuilt && sdk.commit == good.commit && sdk.packageSHA256 == good.packageSHA256)
        #expect(try FileManager.default.contentsOfDirectory(atPath: sandbox.url("support/SDKs").path) == ["0.16.0-aaaaaaaa"])
    }

    /// A new version of the app can carry another package of the same ReXGlue version.
    @Test func replacesAnOlderPackageOfTheSameVersion() async throws {
        func package(_ name: String, note: String) async throws -> SDKCatalog.Release {
            try fakeSDK("\(name)/mac-arm64")
            try sandbox.file("\(name)/mac-arm64/note", note)
            let zip = sandbox.url("\(name).zip")
            let result = try await ProcessRunner.run(ToolCommand(URL(filePath: "/usr/bin/ditto"), ["-c", "-k", "--keepParent", sandbox.url("\(name)/mac-arm64").path, zip.path], folder: sandbox.root, environment: [:])) { _ in }
            #expect(result.succeeded)
            return release(zip, sha256: try #require(try await FileFingerprinter.fingerprint(zip).sha256))
        }
        let manager = manager()
        let old = try await package("first", note: "old"), new = try await package("second", note: "new")
        let first = try await manager.installPackage(old) { _ in }
        let note = first.folder.appending(path: "note")
        #expect(try String(contentsOf: note, encoding: .utf8) == "old")

        // A damaged package leaves the old one in place.
        let damaged = release(sandbox.url("second.zip"), sha256: String(repeating: "0", count: 64))
        await #expect(throws: AppError.self) { try await manager.installPackage(damaged) { _ in } }
        #expect(try String(contentsOf: note, encoding: .utf8) == "old")

        let second = try await manager.installPackage(new) { _ in }
        #expect(second.folder == first.folder && second.packageSHA256 == new.packageSHA256)
        #expect(try String(contentsOf: note, encoding: .utf8) == "new")
        #expect(try await manager.installed() == [second])

        // The same package is not unpacked again.
        try Data("kept".utf8).write(to: note)
        try await manager.installPackage(new) { _ in }
        #expect(try String(contentsOf: note, encoding: .utf8) == "kept")
    }

    /// The package that the app carries, when it is in ThirdParty.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: LiveSDK.package.path))) func unpacksTheSDKOfTheAppOnce() async throws {
        let manager = SDKManager(libraryURL: sandbox.url("support/library.sqlite"), sdkFolder: sandbox.url("support/SDKs"), packages: LiveSDK.package.deletingLastPathComponent(),
                                 logger: AppLogger(folder: sandbox.url("logs")), tools: { ToolFinder() }, registry: sandbox.url("registry"))
        try await manager.add(folder: fakeSDK("old", version: "0.15.0"))
        async let one = manager.current { _ in }
        async let two = manager.current { _ in }
        let (first, second) = try await (one, two)
        #expect(first == second && first.version == SDKCatalog.current.version && first.commit == SDKCatalog.current.commit && first.kind == .prebuilt)
        #expect(try await manager.installed().count == 2)
        #expect(try await manager.current { _ in Issue.record("It is there already") } == first)

        // As after an update of the app that carries another package.
        let library = try LibraryDatabase(url: sandbox.url("support/library.sqlite"))
        try library.put(SDKInstallation(folder: first.folder, version: first.version, commit: first.commit, kind: .prebuilt, packageSHA256: String(repeating: "0", count: 64)))
        try Data().write(to: first.folder.appending(path: "old-file"))
        let updated = try await manager.current { _ in }
        #expect(updated.folder == first.folder && updated.packageSHA256 == SDKCatalog.current.packageSHA256)
        #expect(!FileManager.default.fileExists(atPath: first.folder.appending(path: "old-file").path))
    }

    @Test func saysWhenTheAppHoldsNoSDK() async throws {
        let manager = manager()
        await #expect { try await manager.current { _ in } } throws: { ($0 as? AppError)?.title == "ReXGlue is not in this copy of the app" }
    }

    /// Clones and builds the real SDK, which takes minutes and gigabytes. Set RECOMPSTUDIO_SOURCE_BUILD=1 to run it.
    /// ReXGlue's install step adds an entry to ~/.cmake/packages/rexglue. The test removes the one that points to its own folder.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["RECOMPSTUDIO_SOURCE_BUILD"] == "1"))
    func buildsFromSource() async throws {
        let sdk = try await manager().buildFromSource { event in
            if case .step(let step) = event { print("STEP \(Date.now): \(step)") }
        }
        print("BUILT \(sdk)")
        #expect(sdk.kind == .sourceBuild && sdk.version == SDKCatalog.current.version && sdk.commit == SDKCatalog.current.commit)
        let registry = URL.homeDirectory.appending(path: ".cmake/packages/rexglue")
        for file in try FileManager.default.contentsOfDirectory(at: registry, includingPropertiesForKeys: nil)
        where try String(contentsOf: file, encoding: .utf8).contains(sandbox.root.lastPathComponent) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
