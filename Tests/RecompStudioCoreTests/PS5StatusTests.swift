import Foundation
import Testing
@testable import RecompStudioCore

struct PS5StatusTests {
    private func apply(_ areas: String, version: String = "0.16.1", format: Int = 1) throws -> PS5Overview {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(#"{"format": \#(format), "sdk_version": "\#(version)", "areas": {\#(areas)}}"#.utf8).write(to: folder.appending(path: PS5Overview.fileName))
        return try PS5Overview.load(backend: folder)
    }

    private func test(_ date: String, passed: Bool, console: String = "Own console") -> String {
        #"{"date": "\#(date)", "console": "\#(console)", "system_version": "1", "build": "abc", "passed": \#(passed), "result": "Seen"}"#
    }

    @Test func everythingIsMissingWithoutABackend() throws {
        let overview = try PS5Overview.load(backend: nil)
        #expect(overview.areas.count == 18)
        #expect(Set(overview.areas.map(\.id)).count == 18)
        #expect(overview.count(.missing) == 18)
        #expect(overview.areas.allSatisfy { !$0.interface.isEmpty && !$0.work.isEmpty && !$0.sdkChange.isEmpty })
        #expect(overview.sdkCommit == "62ca06cdb403dcd7c3b87407d8295d6ec90d5e60")
    }

    /// The Linux prototype linked and started the modules, and that must not move any PS5 area.
    @Test func linuxResultDoesNotCount() throws {
        let overview = try PS5Overview.load(backend: nil)
        #expect(overview.elsewhere.map(\.platform) == ["Linux x86-64"])
        #expect(overview.areas.first { $0.id == "start" }?.status == .missing)
    }

    @Test func readsTheBackendStatus() throws {
        let overview = try apply(#""clock": {"status": "compiles"}, "sound": {"status": "tested on hardware", "note": "Tone", "tests": [\#(test("2027-02-02", passed: true)), \#(test("2027-02-01", passed: false))]}"#)
        #expect(overview.count(.missing) == 16)
        #expect(overview.count(.compiles) == 1)
        let sound = overview.areas.first { $0.id == "sound" }
        #expect(sound?.status == .testedOnHardware)
        #expect(sound?.tests.map(\.passed) == [false, true])
    }

    @Test func refusesHardwareClaimWithoutPassedTest() throws {
        for tests in ["", #", "tests": []"#, #", "tests": [\#(test("2027-02-01", passed: true)), \#(test("2027-02-02", passed: false))]"#, #", "tests": [\#(test("2027-02-01", passed: true, console: " "))]"#] {
            for status in ["tested on hardware", "partly tested on hardware"] {
                #expect(throws: AppError.self) { try apply(#""sound": {"status": "\#(status)"\#(tests)}"#) }
            }
        }
    }

    @Test func refusesWhatItDoesNotKnow() {
        #expect(throws: AppError.self) { try apply(#""sound": {"status": "works"}"#) }
        #expect(throws: AppError.self) { try apply(#""trophies": {"status": "written"}"#) }
        #expect(throws: AppError.self) { try apply("", version: "0.9.0") }
        #expect(throws: AppError.self) { try apply("", format: 2) }
        #expect(throws: AppError.self) { try PS5Overview.load(backend: URL(filePath: "/nonexistent")) }
    }

    /// The status file of this project's own PS5 code, when it is there.
    @Test func readsTheProjectsOwnStatusFile() throws {
        let backend = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "recompstudio-ps5-runtime")
        guard FileManager.default.fileExists(atPath: backend.appending(path: PS5Overview.fileName).path) else { return }
        let overview = try PS5Overview.load(backend: backend)
        #expect(overview.count(.missing) == 0)
        #expect(overview.areas.first { $0.id == "memory" }?.tests.isEmpty == false)
        #expect(overview.areas.first { $0.id == "graphics" }?.tests.isEmpty == false)
    }
}
