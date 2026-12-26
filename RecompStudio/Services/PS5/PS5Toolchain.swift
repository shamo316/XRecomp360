import Foundation

/// One part that a PS5 build needs.
public struct PS5ToolReport: Identifiable, Sendable, Equatable {
    public enum Part: String, Sendable, CaseIterable {
        case virtualMachine, linux, compiler, toolkit, cxxLibrary, rexglueSource, graphics, packager, testProgram

        public var title: String {
            switch self {
            case .virtualMachine: "Virtual machine tool (Lima)"
            case .linux: "Linux build system"
            case .compiler: "Clang and lld"
            case .toolkit: "PS5 homebrew toolkit (ps5-payload-sdk)"
            case .cxxLibrary: "C++ library for the PS5"
            case .rexglueSource: "ReXGlue \(SDKCatalog.current.version) source"
            case .graphics: "Vulkan driver for the PS5 (RADV)"
            case .packager: "Package tools (PS5 UltraPack and Packwright)"
            case .testProgram: "Console test program"
            }
        }
    }

    public enum State: Sendable, Equatable {
        case present
        case missing
        /// It could not be looked at, which is not the same as missing.
        case unknown
        case unusable
    }

    public var part: Part
    public var state: State
    public var detail: String
    /// A command to copy, or `nil`.
    public var command: String?

    public var id: String { part.rawValue }
}

/// Looks at the PS5 build tools. It installs, starts and builds nothing.
public struct PS5Toolchain: Sendable {
    /// The folder that `tools/ps5-check/README.md` describes.
    public let folder: URL
    public let backend: URL?

    public init(folder: URL, backend: URL?) {
        self.folder = folder
        self.backend = backend
    }

    private var isPartOfApp: Bool { backend?.path.contains(".app/Contents/") == true }

    /// The oldest compiler whose C++ library has what ReXGlue uses (`std::atomic_ref`).
    static let oldestLLVM = 19

    private static let sourceFolder = "/root/sdk-\(SDKCatalog.current.version)"

    static let probe = """
        S=/root/ps5sdk; T=$S/target
        echo "clang=$(clang-20 --version 2>/dev/null | head -1)"; echo "lld=$(ld.lld-20 --version 2>/dev/null)"
        echo "arm=$(/usr/lib/llvm-20-arm64/bin/clang --version 2>/dev/null | head -1)"
        [ -x $S/bin/prospero-clang ] && [ -f $T/lib/crt1.o ] && echo toolkit=yes
        [ -f $T/lib/libc++.a ] && echo "cxx=$(sed -n 's/^#.*define _LIBCPP_VERSION \\([0-9]*\\).*/\\1/p' $T/include/c++/v1/__config | head -1)"
        R=/root/radv/work; [ -f $R/test/libradv.a ] && [ -x $R/app/tool ] && echo driver=yes
        [ -f /root/sdk-\(SDKCatalog.current.version)/CMakeLists.txt ] && echo source=yes; echo end=yes
        """

    public func report() async -> [PS5ToolReport] {
        let limactl = folder.appending(path: "lima/bin/limactl")
        let start = "\(quoted(folder.appending(path: "start.sh").path))"
        var environment = ToolFinder().environment
        environment["LIMA_HOME"] = folder.appending(path: "home").path
        let inside: [PS5ToolReport.Part] = [.compiler, .toolkit, .cxxLibrary, .rexglueSource, .graphics]
        func unseen(_ reason: String) -> [PS5ToolReport] { inside.map { PS5ToolReport(part: $0, state: .unknown, detail: reason) } }

        var reports: [PS5ToolReport] = []
        let version = await output(ToolCommand(limactl, ["--version"], folder: folder, environment: environment))
        if let version {
            reports.append(PS5ToolReport(part: .virtualMachine, state: .present, detail: version))
            let status = await output(ToolCommand(limactl, ["list", "ps5check", "--format", "{{.Status}}"], folder: folder, environment: environment))
            switch status {
            case "Running":
                let answer = await output(ToolCommand(folder.appending(path: "vm.sh"), ["x64", "sh", "-c", Self.probe], folder: folder, environment: environment))
                if let answer, answer.contains("end=yes") {
                    reports.append(PS5ToolReport(part: .linux, state: .present, detail: "Running"))
                    reports += Self.parse(answer, backend: backend)
                } else {
                    reports.append(PS5ToolReport(part: .linux, state: .unusable, detail: "It runs, but its x86-64 system does not answer.", command: start))
                    reports += unseen("Not checked, because the Linux build system does not answer.")
                }
            case let status? where !status.isEmpty:
                reports.append(PS5ToolReport(part: .linux, state: .unknown, detail: "\(status). Start it to check the tools inside.", command: start))
                reports += unseen("Not checked, because the Linux build system is not running.")
            default:
                reports.append(PS5ToolReport(part: .linux, state: .missing, detail: "There is no virtual machine named ps5check."))
                reports += unseen("Not checked, because there is no Linux build system.")
            }
        } else {
            let exists = FileManager.default.fileExists(atPath: limactl.path)
            reports.append(PS5ToolReport(part: .virtualMachine, state: exists ? .unusable : .missing, detail: exists ? "It is there, but it does not start." : "There is no lima/bin/limactl in this folder."))
            reports.append(PS5ToolReport(part: .linux, state: .unknown, detail: "Not checked, because it needs the virtual machine tool."))
            reports += unseen("Not checked, because it needs the virtual machine tool.")
        }
        reports.append(Self.packager(beside: folder))
        // Nothing is built into the app's own folder, so its commands and test program are only for a runtime folder of its own.
        if isPartOfApp { return reports.map { PS5ToolReport(part: $0.part, state: $0.state, detail: $0.detail) } }
        reports.append(Self.testProgram(in: backend))
        return reports
    }

    static func parse(_ answer: String, backend: URL? = nil) -> [PS5ToolReport] {
        var values: [String: String] = [:]
        for line in answer.split(whereSeparator: \.isNewline) {
            guard let equals = line.firstIndex(of: "=") else { continue }
            values[String(line[..<equals])] = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }
        func value(_ key: String) -> String? { values[key].flatMap { $0.isEmpty ? nil : $0 } }

        let compiler = [value("clang"), value("lld")].compactMap(\.self)
        var reports = [PS5ToolReport(part: .compiler, state: compiler.count == 2 ? .present : .missing, detail: compiler.isEmpty ? "Neither clang-20 nor ld.lld-20 was found." : (compiler + [value("arm").map { "For Apple chips: \($0)" } ?? "Games are compiled with the Intel one, which is slower."]).joined(separator: "\n"))]
        reports.append(PS5ToolReport(part: .toolkit, state: value("toolkit") == nil ? .missing : .present, detail: value("toolkit") == nil ? "Not found in /root/ps5sdk." : "/root/ps5sdk in the Linux build system"))
        if let number = value("cxx").flatMap(Int.init) {
            let major = number / 10_000
            reports.append(PS5ToolReport(part: .cxxLibrary, state: major >= oldestLLVM ? .present : .unusable, detail: major >= oldestLLVM ? "From LLVM \(major)" : "From LLVM \(major). ReXGlue needs \(oldestLLVM) or newer."))
        } else {
            reports.append(PS5ToolReport(part: .cxxLibrary, state: .missing, detail: "Not found in the toolkit."))
        }
        reports.append(PS5ToolReport(part: .rexglueSource, state: value("source") == nil ? .missing : .present, detail: value("source") == nil ? "Not found in \(sourceFolder)." : "\(sourceFolder) in the Linux build system"))
        let driver = value("driver") != nil
        reports.append(PS5ToolReport(part: .graphics, state: driver ? .present : .missing, detail: driver ? "/root/radv/work in the Linux build system" : "Not built yet. Games need it, and the console test program does not.",
                                     command: driver ? nil : backend.map { quoted($0.appending(path: "graphics/build-on-mac.sh").path) }))
        return reports
    }

    /// The two programs that `make-pkg.sh` of the PS5 backend runs.
    static func packager(beside folder: URL) -> PS5ToolReport {
        let tools = PS5Kit.packageTools(folder)
        let missing = ["ultrapack/PS5 UltraPack.app/Contents/Resources/backend/native/ultrapkg-tool", "packwright/Packwright.app/Contents/MacOS/Packwright"]
            .filter { !FileManager.default.isExecutableFile(atPath: tools.appending(path: $0).path) }
        return PS5ToolReport(part: .packager, state: missing.isEmpty ? .present : .missing, detail: missing.isEmpty ? tools.path : "Not found in \(tools.path): \(missing.joined(separator: ", "))")
    }

    static func testProgram(in backend: URL?) -> PS5ToolReport {
        guard let backend else { return PS5ToolReport(part: .testProgram, state: .unknown, detail: "Choose the PS5 backend folder below to check it.") }
        let file = backend.appending(path: "out/homebrew/RecompForgeTest/eboot.elf")
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            return PS5ToolReport(part: .testProgram, state: .missing, detail: "Not built yet.", command: quoted(backend.appending(path: "build-on-mac.sh").path))
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 16 << 20), isHomebrewELF(data) else {
            return PS5ToolReport(part: .testProgram, state: .unusable, detail: "\(file.path) is not a homebrew program for the PS5.")
        }
        return PS5ToolReport(part: .testProgram, state: .present, detail: "\(file.path)\nBuilt. This does not say that it works on a console.")
    }

    /// A 64-bit Intel program for FreeBSD that names console libraries. A Linux, Mac or PC program is refused.
    static func isHomebrewELF(_ data: Data) -> Bool {
        let head = [UInt8](data.prefix(20))
        return head.count == 20 && head.starts(with: [0x7F, 0x45, 0x4C, 0x46, 2, 1, 1, 9]) && head[18] == 0x3E && head[19] == 0
            && data.range(of: Data("libkernel".utf8)) != nil && data.range(of: Data(".sprx\0".utf8)) != nil
    }

    private func output(_ command: ToolCommand) async -> String? {
        guard let (result, output, errors) = try? await ProcessRunner.capture(command), result.succeeded else { return nil }
        return (output.isEmpty ? errors : output).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private func quoted(_ path: String) -> String { ToolCommand(URL(filePath: path), [], folder: URL(filePath: "/"), environment: [:]).display }
