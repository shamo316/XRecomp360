import Foundation
import os
import Testing
@testable import RecompStudioCore

@Suite struct ProcessRunnerTests {
    let sandbox: Sandbox
    init() throws { sandbox = try Sandbox() }

    private func shell(_ script: String) -> ToolCommand {
        ToolCommand(URL(filePath: "/bin/sh"), ["-c", script], folder: sandbox.root, environment: ToolFinder().environment)
    }

    @Test func keepsStreamsApartAndSplitsLines() async throws {
        let (result, output, errors) = try await ProcessRunner.capture(shell(#"printf 'one\ntwo\rthree\r\nlast'; printf 'bad\n' >&2; exit 3"#))
        #expect(output == "one\ntwo\nthree\nlast")
        #expect(errors == "bad")
        #expect(result.status == 3 && !result.succeeded && !result.wasCancelled && !result.endedBySignal)
    }

    @Test func passesLinesOnWhileTheToolRuns() async throws {
        let first = OSAllocatedUnfairLock<Date?>(initialState: nil)
        let result = try await ProcessRunner.run(shell("echo early; sleep 1")) { _ in first.withLock { $0 = $0 ?? .now } }
        let seen = try #require(first.withLock { $0 })
        #expect(result.endedAt.timeIntervalSince(seen) > 0.7)
    }

    @Test func readsALotOfOutput() async throws {
        let count = OSAllocatedUnfairLock(initialState: 0)
        let result = try await ProcessRunner.run(shell("i=0; while [ $i -lt 20000 ]; do echo line $i; echo error $i >&2; i=$((i+1)); done")) { _ in count.withLock { $0 += 1 } }
        #expect(result.succeeded)
        #expect(count.withLock { $0 } == 40_000)
    }

    @Test func missingToolGivesAClearMessage() async throws {
        let command = ToolCommand(sandbox.url("no-such-tool"), [], folder: sandbox.root, environment: [:])
        await #expect { try await ProcessRunner.run(command) { _ in } } throws: { ($0 as? AppError)?.title == "no-such-tool was not found" }
    }

    /// The child ignores an interrupt, so it must be stopped by a later step. Its own child must end too.
    @Test(arguments: ["sleep 60 & echo $! > child; wait", "trap '' INT TERM; sleep 60 & echo $! > child; while true; do sleep 1; done"])
    func cancellingStopsTheToolAndItsChildren(script: String) async throws {
        let command = shell(script)
        let task = Task { try await ProcessRunner.run(command, grace: 0.5) { _ in } }
        let file = sandbox.url("child")
        var child: pid_t?
        for _ in 0..<100 where child == nil {
            try await Task.sleep(for: .milliseconds(50))
            child = (try? String(contentsOf: file, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        let pid = try #require(child)
        let identity = try #require(ProcessIdentity(pid))
        #expect(identity.isRunning)
        let start = Date.now
        task.cancel()
        let result = try await task.value
        #expect(result.wasCancelled && !result.succeeded)
        #expect(Date.now.timeIntervalSince(start) < 4)
        #expect(!identity.isRunning)
    }

    @Test func findsToolsAndSaysWhatIsMissing() async throws {
        func tool(_ name: String, _ script: String) throws {
            let url = try sandbox.file("tools/\(name)", "#!/bin/sh\n\(script)\n")
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        try tool("cmake", "echo 'cmake version 3.20.1'")
        try tool("ninja", "echo 1.13.2")
        try tool("git", "echo 'xcode-select: note: No developer tools were found' >&2; exit 1")
        let finder = ToolFinder(extraFolder: sandbox.url("tools"), vulkanRoot: sandbox.url("none"), standardFolders: [])
        let report = Dictionary(uniqueKeysWithValues: await finder.report().map { ($0.tool, $0) })
        #expect(report[.cmake]?.state == .tooOld(minimum: "3.25"))
        #expect(report[.ninja]?.isReady == true && report[.ninja]?.version?.description == "1.13.2")
        #expect(report[.git]?.state == .broken(reason: "xcode-select: note: No developer tools were found"))
        #expect(report[.compiler]?.state == .missing && report[.vulkanSDK]?.state == .missing)
    }

    @Test func comparesVersionsAsNumbers() throws {
        let (old, new) = (try #require(ToolVersion("3.9")), try #require(ToolVersion("3.25")))
        #expect(old < new)
        #expect(ToolVersion("4.0") == ToolVersion("cmake version 4"))
    }

    @Test func showsACommandThatCanBePasted() {
        let command = ToolCommand(URL(filePath: "/bin/echo"), ["a b", "it's", "-DX=1"], folder: sandbox.root, environment: [:])
        #expect(command.display == #"/bin/echo 'a b' 'it'\''s' -DX=1"#)
    }
}
