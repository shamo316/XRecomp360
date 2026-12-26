import Foundation
import Testing
@testable import RecompStudioCore

struct PS5ToolchainTests {
    private func state(_ reports: [PS5ToolReport], _ part: PS5ToolReport.Part) -> PS5ToolReport.State? { reports.first { $0.part == part }?.state }

    @Test func readsTheAnswerFromLinux() {
        let reports = PS5Toolchain.parse("clang=Ubuntu clang version 20.1.2\nlld=Ubuntu LLD 20.1.2\ntoolkit=yes\ncxx=200108\nsource=yes\nend=yes")
        #expect(state(reports, .compiler) == .present)
        #expect(state(reports, .toolkit) == .present)
        #expect(state(reports, .cxxLibrary) == .present)
        #expect(state(reports, .graphics) == .missing)
        #expect(state(reports, .rexglueSource) == .present)
        #expect(state(PS5Toolchain.parse("driver=yes"), .graphics) == .present)
        func compiler(_ more: String) -> PS5ToolReport? { PS5Toolchain.parse("clang=x\nlld=y\n" + more).first { $0.part == .compiler } }
        #expect(compiler("arm=z")?.detail == "x\ny\nFor Apple chips: z")
        #expect(compiler("arm=")?.state == .present, "Games can also be compiled with the Intel one")
    }

    @Test func reportsWhatIsMissingOrTooOld() {
        #expect(PS5Toolchain.parse("clang=\nlld=\nend=yes").allSatisfy { $0.state == .missing })
        #expect(state(PS5Toolchain.parse("cxx=180108"), .cxxLibrary) == .unusable)
        #expect(state(PS5Toolchain.parse("clang=x\nlld="), .compiler) == .missing)
    }

    /// What was not looked at must not be called missing.
    @Test func emptyFolderHasNoVirtualMachine() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let reports = await PS5Toolchain(folder: folder, backend: folder).report()
        #expect(reports.map(\.part) == PS5ToolReport.Part.allCases)
        #expect(state(reports, .virtualMachine) == .missing)
        #expect(state(reports, .toolkit) == .unknown)
        #expect(state(reports, .packager) == .missing)
        #expect(state(reports, .testProgram) == .missing)
    }

    @Test func refusesProgramsForOtherSystems() {
        func elf(system: UInt8, machine: UInt8, text: String) -> Data { Data([0x7F, 0x45, 0x4C, 0x46, 2, 1, 1, system] + [UInt8](repeating: 0, count: 10) + [machine, 0]) + Data(text.utf8) }
        #expect(PS5Toolchain.isHomebrewELF(elf(system: 9, machine: 0x3E, text: "libkernel_web.sprx\0")))
        #expect(!PS5Toolchain.isHomebrewELF(elf(system: 0, machine: 0x3E, text: "libkernel_web.sprx\0")))
        #expect(!PS5Toolchain.isHomebrewELF(elf(system: 9, machine: 0xB7, text: "libkernel_web.sprx\0")))
        #expect(!PS5Toolchain.isHomebrewELF(elf(system: 9, machine: 0x3E, text: "libc.so.7\0")))
        #expect(!PS5Toolchain.isHomebrewELF(Data([0xCF, 0xFA, 0xED, 0xFE])))
    }

    /// Looks at the real folder when `PS5_TOOLCHAIN` names it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PS5_TOOLCHAIN"] != nil)) func realFolder() async {
        let environment = ProcessInfo.processInfo.environment
        for report in await PS5Toolchain(folder: URL(filePath: environment["PS5_TOOLCHAIN"]!), backend: environment["PS5_BACKEND"].map { URL(filePath: $0) }).report() {
            print("TOOL \(report.part.rawValue) \(report.state): \(report.detail)")
        }
    }
}
