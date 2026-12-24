import Foundation
import Testing
@testable import RecompStudioCore

@Suite struct ParserTests {
    private func read<P: OutputParser>(_ text: String, _ parser: P) -> P {
        var parser = parser
        for line in text.components(separatedBy: "\n") { parser.read(OutputLine(.stderr, line)) }
        return parser
    }

    /// Printed by ReXGlue 0.15.0 for the synthetic executable with a call into empty space.
    @Test func readsAFailedCodegen() {
        let parser = read("""
            Recompiling syn
            default.xex
              Title ID: 12345678
              Media ID: 11223344
              Version:  0.0.0.3

              start  default.xex
              phase  default.xex: Validate
            Analyze: found 1 errors
            === ANALYSIS ERRORS ===
            UnresolvedCall (1):
              0x82001600 from 0x82001000: bl 0x82001600 from 0x82001000 has a target in no function
            Total: 1 errors
            Failed: Validation failed: 1 unresolved calls, 0 millicode errors
            """, ReXGlueOutputParser(sdkVersion: "0.15.0"))
        #expect(parser.activity == RunActivity("default.xex: Validate"))
        #expect(parser.diagnostics == [Diagnostic(.error, "bl 0x82001600 from 0x82001000 has a target in no function", address: "0x82001600", callSite: "0x82001000", category: "UnresolvedCall")])
        #expect(parser.summary == "Validation failed: 1 unresolved calls, 0 millicode errors")
        #expect(parser.image == ImageIdentity(name: "default.xex", titleID: "12345678", mediaID: "11223344", version: "0.0.0.3"))
    }

    @Test func doesNotGuessAtAnUnknownVersion() {
        let parser = read("  phase  a: Scan\nFailed: x", ReXGlueOutputParser(sdkVersion: "0.99.0"))
        #expect(parser.activity == RunActivity("Running") && parser.diagnostics.isEmpty)
    }

    @Test func readsBuildOutput() {
        var parser = read("""
            CMake Warning at CMakeLists.txt:4 (message):
              Something is

              odd

            -- Found ReXGlue SDK 0.15.0 at (/a b/sdk)
            [2/9] Building CXX object CMakeFiles/x.dir/Release/src/main.cpp.o
            /p/src/main.cpp:12:5: error: use of undeclared identifier 'x'
            /p/src/main.cpp:12:5: error: use of undeclared identifier 'x'
            /p/src/main.cpp:14:1: warning: unused
            Undefined symbols for architecture arm64:
              "_missing", referenced from:
                  _main in main.cpp.o
            ld: symbol(s) not found for architecture arm64
            ninja: build stopped: subcommand failed.
            CMake Error: could not load cache
            """, BuildOutputParser())
        parser.finish()
        #expect(parser.sdkFolder == "/a b/sdk")
        #expect(parser.activity == RunActivity("Building CXX object main.cpp.o", step: 2, totalSteps: 9))
        #expect(parser.summary == "build stopped: subcommand failed.")
        #expect(parser.diagnostics.map(\.message) == ["Something is odd", "use of undeclared identifier 'x'", "unused", "Undefined symbol: _missing", "could not load cache"])
        #expect(parser.diagnostics[1].location == "/p/src/main.cpp:12")
        #expect(parser.diagnostics.map(\.severity) == [.warning, .error, .warning, .error, .error])
    }

    @Test func keepsMixedStreamsApart() {
        var parser = BuildOutputParser()
        for (source, text) in [
            (OutputLine.Source.stderr, "CMake Warning (unused-cli):"), (.stdout, "-- Build files have been written to: /p"),
            (.stderr, "  Manually-specified variables were not used by the project:"), (.stderr, ""), (.stderr, "    CMAKE_C_FLAGS"),
            (.stdout, "ninja: error: rebuilding 'build.ninja': interrupted by user"),
        ] { parser.read(OutputLine(source, text)) }
        parser.finish()
        #expect(parser.diagnostics.isEmpty)
    }

    @Test func changesOnlyTheGamePaths() throws {
        let text = """
            # Mine
            [project]
            name = "syn"
            game_root = "assets"   # old
            hook_sources = ["src"]

            [entrypoint]
            file_path = "assets/default.xex"
            includes = []
            [[modules]]
            file_path = "assets/a.dll"

            """
        let result = try RexManifestEditor.settingGame(in: text, gameRoot: "/g/It's \"é\\", entrypoint: "sub/default.xex")
        let manifest = RexManifestReader.parse(result, url: URL(filePath: "/p/syn_manifest.toml"))
        #expect(manifest.gameRoot == "/g/It's \"é\\" && manifest.entrypointPath == "sub/default.xex")
        #expect(result.contains("file_path = \"assets/a.dll\""))
        let (before, after) = (text.components(separatedBy: "\n"), result.components(separatedBy: "\n"))
        #expect(before.count == after.count)
        #expect(zip(before, after).filter { $0 != $1 }.count == 2)
    }

    @Test func leavesAManifestInAnotherFormAlone() {
        #expect(throws: AppError.self) {
            try RexManifestEditor.settingGame(in: "project = { game_root = \"a\" }\n[entrypoint]\nfile_path = \"b\"", gameRoot: "/g", entrypoint: "x")
        }
    }
}
