import CryptoKit
import Foundation

/// A hook or an own implementation of a console function in the project sources.
public struct HookSite: Sendable, Equatable {
    /// The macro, such as REX_HOOK_RAW.
    public var macro: String
    public var name: String
    /// Set for a hook in the middle of a function.
    public var address: UInt32?
    public var file: URL
    public var line: Int
    /// True when it runs the original code too.
    public var callsOriginal: Bool
    public var digest: String

    /// A stub logs the call and does no work.
    public var isStub: Bool { macro.hasPrefix("REX_STUB") || macro.hasPrefix("REX_EXPORT_STUB") }
}

/// Finds the hook macros of `rex/ppc/hook.h` in the sources. It reads text and does not run the preprocessor, as ReXGlue itself does for its hook sources.
public struct HookScanner: Sendable {
    public private(set) var hooks: [String: HookSite] = [:]
    /// Own implementations of console functions.
    public private(set) var exports: [String: HookSite] = [:]
    public private(set) var middle: [HookSite] = []

    public init() {}

    public init(sources folder: URL) {
        let names = ((try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? []).sorted()
        for name in names where ["cpp", "cc", "h", "hpp"].contains((name as NSString).pathExtension) {
            let file = folder.appending(path: name)
            if let text = try? String(contentsOf: file, encoding: .utf8) { add(text, file: file) }
        }
    }

    mutating func add(_ text: String, file: URL) {
        let code = Self.withoutComments(text)
        let pattern = /\b(REX_HOOK_RAW|REX_HOOK|REX_DETOUR|REX_STUB_LOG|REX_STUB_RETURN|REX_STUB|REX_EXPORT_STUB_RETURN|REX_EXPORT_STUB|REX_EXPORT|REX_MIDASM_AT)\s*\(\s*(\w+)\s*(?:,\s*0x([0-9A-Fa-f]+))?/
        let matches = Array(code.matches(of: pattern))
        for (index, match) in matches.enumerated() {
            // A macro that is defined here is not a use of it.
            let lineStart = code[..<match.range.lowerBound].lastIndex(of: "\n").map(code.index(after:)) ?? code.startIndex
            if code[lineStart..<match.range.lowerBound].contains("#") { continue }
            let end = index + 1 < matches.count ? matches[index + 1].range.lowerBound : code.endIndex
            let body = code[match.range.lowerBound..<end]
            let macro = String(match.1), name = String(match.2)
            var site = HookSite(
                macro: macro, name: name, address: nil, file: file, line: code[..<match.range.lowerBound].count { $0 == "\n" } + 1,
                callsOriginal: macro == "REX_DETOUR" || macro == "REX_MIDASM_AT" || body.contains("__imp__\(name)"),
                digest: SHA256.hash(data: Data(body.split(whereSeparator: \.isWhitespace).joined(separator: " ").utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
            )
            if macro == "REX_MIDASM_AT" {
                site.address = match.3.flatMap { UInt32($0, radix: 16) }
                middle.append(site)
            } else if macro.hasPrefix("REX_EXPORT") {
                if name.hasPrefix("__imp__") { exports[String(name.dropFirst("__imp__".count))] = site }
            } else {
                hooks[name] = site
            }
        }
    }

    /// Replaces comments with spaces and keeps the line breaks, so that line numbers stay right.
    static func withoutComments(_ text: String) -> String {
        var result = "", rest = Substring(text)
        result.reserveCapacity(text.utf8.count)
        while let character = rest.first {
            if rest.hasPrefix("//") {
                rest = rest[(rest.firstIndex(where: \.isNewline) ?? rest.endIndex)...]
            } else if rest.hasPrefix("/*") {
                let end = rest.range(of: "*/")?.upperBound ?? rest.endIndex
                result += rest[..<end].map { $0.isNewline ? "\n" : " " }.joined()
                rest = rest[end...]
            } else if character == "\"" || character == "'" {
                result.append(character)
                rest = rest.dropFirst()
                while let inner = rest.first, inner != character, !inner.isNewline {
                    let count = inner == "\\" ? 2 : 1
                    result += rest.prefix(count)
                    rest = rest.dropFirst(count)
                }
                if rest.first == character {
                    result.append(character)
                    rest = rest.dropFirst()
                }
            } else {
                result.append(character)
                rest = rest.dropFirst()
            }
        }
        return result
    }
}

/// Hooks in the form of the SDK's own documentation, `docs/site/pages/codegen/hooks.md`.
public enum HookTemplate: String, CaseIterable, Sendable, Identifiable {
    case around, replace, log, returnValue, middle

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .around: "Run code around the original"
        case .replace: "Replace the function"
        case .log: "Log the call and do nothing"
        case .returnValue: "Return a fixed value"
        case .middle: "Run code at one instruction"
        }
    }

    public var explanation: String {
        switch self {
        case .around: "The hook calls the original, so the game behaves as before until you add code."
        case .replace: "The original does not run. The hook returns 0 until you write the function."
        case .log: "The original does not run. Each call is written to the log of the program."
        case .returnValue: "The original does not run. The hook only returns the value."
        case .middle: "Your code runs before the instruction, and then the function goes on."
        }
    }

    /// `name` is the function, or the name of the hook itself for `middle`.
    public func code(name: String, value: UInt32 = 0, address: UInt32 = 0) -> String {
        switch self {
        case .around: """
            REX_EXTERN(__imp__\(name));
            REX_HOOK_RAW(\(name)) {
              // Registers are in ctx, such as ctx.r3.u32 for the first argument.
              __imp__\(name)(ctx, base);
              // Here ctx.r3 holds the result of the original.
            }
            """
        case .replace: """
            REX_HOOK_RAW(\(name)) {
              // Registers are in ctx, such as ctx.r3.u32 for the first argument. The result goes into ctx.r3.
              ctx.r3.u64 = 0;
            }
            """
        case .log: "REX_STUB_LOG(\(name), \"\(name) was called\");"
        case .returnValue: "REX_STUB_RETURN(\(name), \(value));"
        case .middle: """
            REX_MIDASM_HOOK(\(name), (PPCContext& ctx)) {
              // Registers are in ctx, such as ctx.r3.u32.
            }
            REX_MIDASM_AT(\(name), \(address.hexAddress), before, ctx);
            """
        }
    }

    var header: String { self == .middle ? "rex/ppc/midasm.h" : "rex/ppc/hook.h" }
}
