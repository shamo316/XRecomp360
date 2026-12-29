import CryptoKit
import Foundation

/// The function list of one module, read from its generated code.
public struct FunctionBatch: Sendable {
    public var functions: [GameFunction]
    public var calls: [FunctionCall]
    /// The number of functions in codegen's own partition file.
    public var reported: Int
    public var sdkVersion: String?
    public var stamp: String
    /// The section digest that codegen wrote, when there is one.
    public var codeIdentity: String?

    public init(functions: [GameFunction], calls: [FunctionCall], reported: Int, sdkVersion: String?, stamp: String, codeIdentity: String?) {
        self.functions = functions
        self.calls = calls
        self.reported = reported
        self.sdkVersion = sdkVersion
        self.stamp = stamp
        self.codeIdentity = codeIdentity
    }
}

/// Reads what ReXGlue 0.15 writes: the function map in `<name>_init.cpp`, `codegen.partition.json`, and the bodies in
/// `<name>_recomp.N.cpp`. It checks its result against codegen's count and reports a difference instead of a guess.
public enum FunctionImporter {
    /// Changes whenever codegen writes the map or a body again. `nil` when there is no generated code.
    public static func stamp(of folder: URL) -> String? {
        guard let (map, partition) = try? files(in: folder) else { return nil }
        return [map, partition, folder.appending(path: "codegen.stamp")].map { url in
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            return "\((attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)/\((attributes?[.size] as? NSNumber)?.int64Value ?? -1)"
        }.joined(separator: " ")
    }

    private static func files(in folder: URL) throws -> (map: URL, partition: URL)? {
        let partition = folder.appending(path: "codegen.partition.json")
        guard FileManager.default.fileExists(atPath: partition.path) else { return nil }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix("_init.cpp") }
        return names.count == 1 ? (folder.appending(path: names[0]), partition) : nil
    }

    /// `prefix` is the release name and `_` in a project with several releases, where ReXGlue puts it before every name.
    @concurrent
    public static func read(_ folder: URL, prefix: String = "", sdkVersion: String?) async throws -> FunctionBatch {
        guard sdkVersion.map(ReXGlueOutputParser.knows) == true else {
            throw AppError(title: "The generated code could not be read", explanation: "XRecomp360 does not know the format of ReXGlue \(sdkVersion ?? "without a version").", suggestion: "The code itself is not affected. Use ReXGlue 0.15 for the function list.")
        }
        guard let (map, partition) = try files(in: folder), let stamp = stamp(of: folder) else {
            throw AppError(title: "There is no generated code yet", explanation: "\(folder.path) has no function map.", suggestion: "Generate code on the Recompiler page.")
        }
        struct Partition: Decodable { var assignments: [String: Int] }
        let assignments = try JSONDecoder().decode(Partition.self, from: Data(contentsOf: partition)).assignments
        let mapText = String(decoding: try Data(contentsOf: map, options: .mappedIfSafe), as: UTF8.self)
        let found = try await bodies(in: folder, prefix: prefix)
        let bodies = Dictionary(found.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        // ReXGlue has code of its own for a few functions, such as those for fibers. They are in the map, but not in the partition file and not in the generated code.
        let addresses = try readMap(mapText, prefix: prefix).filter { !$0.key.hasPrefix("rexshim_") || bodies[$0.key] != nil }
        var functions: [GameFunction] = [], calls: [FunctionCall] = []
        functions.reserveCapacity(addresses.count)
        for (name, address) in addresses where !name.hasPrefix("__imp__") {
            var function = GameFunction(address: address, name: name)
            if let body = bodies[name] {
                function.instructions = body.instructions
                function.file = body.file
                function.firstLine = body.firstLine
                function.lastLine = body.lastLine
                function.unresolved = body.unresolved
                function.untranslated = body.untranslated
                function.digest = body.digest
                for callee in body.calls.sorted() {
                    if callee.hasPrefix("__imp__") {
                        function.imports.append(String(callee.dropFirst("__imp__".count)))
                    } else if let target = addresses[callee] {
                        calls.append(FunctionCall(caller: address, callee: target))
                    }
                }
            }
            functions.append(function)
        }
        functions.sort { $0.address < $1.address }
        guard functions.count == assignments.count, functions.allSatisfy({ $0.file != nil }) else {
            let without = functions.count { $0.file == nil }
            throw AppError(
                title: "The function list does not match codegen's",
                explanation: "The function map has \(functions.count) functions, \(without) of them without a body, and codegen's partition file has \(assignments.count).",
                suggestion: "Generate the code again. If this stays, the list is not shown, because it would be incomplete."
            )
        }
        return FunctionBatch(functions: functions, calls: calls, reported: assignments.count, sdkVersion: sdkVersion, stamp: stamp, codeIdentity: digest(in: folder, map: mapText))
    }

    private static func bodies(in folder: URL, prefix: String = "") async throws -> [ScannedFunction] {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains("_recomp.") && $0.hasSuffix(".cpp") }
        var found: [ScannedFunction] = []
        try await withThrowingTaskGroup(of: [ScannedFunction].self) { group in
            for name in names {
                group.addTask { try scan(Data(contentsOf: folder.appending(path: name), options: .mappedIfSafe), file: name, prefix: prefix) }
            }
            for try await part in group { found += part }
        }
        try Task.checkCancellation()
        return found
    }

    /// Mistakes in generated code that codegen itself does not report.
    struct CodeCheck: Sendable {
        /// Functions that jump to places which are not in them. The compiler refuses these.
        var broken: [(address: UInt32, missing: [UInt32])] = []
        /// Functions without a single instruction. ReXGlue writes one when a hint does not point to code.
        var empty: Set<UInt32> = []
        /// Functions that the code calls and that were not written. The program cannot be linked with one of them.
        var absent: Set<UInt32> = []
        /// Functions with an instruction that ReXGlue could not translate, and the names of these instructions.
        var untranslated = 0
        var unknownInstructions: Set<String> = []
        /// Functions with a branch to a place where ReXGlue found no code. The game stops at one of them, or goes on in the wrong place.
        var lost: [UInt32] = []
        /// Those of them that go on a little further ahead, behind the game's code for errors. ReXGlue ended them before their last part.
        var cutShort: [(address: UInt32, missing: [UInt32])] = []
        /// Where all functions start, in order.
        var starts: [UInt32] = []
    }

    @concurrent
    static func check(_ folder: URL) async throws -> CodeCheck {
        guard let (map, _) = try files(in: folder) else {
            throw AppError(title: "There is no generated code yet", explanation: "\(folder.path) has no function map.", suggestion: "Generate the code again.")
        }
        let addresses = try readMap(String(decoding: try Data(contentsOf: map, options: .mappedIfSafe), as: UTF8.self), prefix: "")
        var result = CodeCheck()
        result.starts = addresses.filter { !$0.key.hasPrefix("__imp__") }.map(\.value).sorted()
        let written = try await bodies(in: folder), names = Set(written.map(\.name))
        result.absent = Set(addresses.filter { !$0.key.hasPrefix("__imp__") && !names.contains($0.key) }.values)
        for body in written {
            if !body.untranslated.isEmpty { result.untranslated += 1 }
            result.unknownInstructions.formUnion(body.untranslated)
            guard let address = addresses[body.name] else { continue }
            if body.losesItsWay { result.lost.append(address) }
            if !body.partsAhead.isEmpty { result.cutShort.append((address, body.partsAhead.sorted())) }
            if body.instructions == 0 { result.empty.insert(address) }
            if !body.missingLabels.isEmpty { result.broken.append((address, body.missingLabels)) }
        }
        result.broken.sort { $0.address < $1.address }
        result.lost.sort()
        result.cutShort.sort { $0.address < $1.address }
        return result
    }

    /// The entries of `kPPCFuncMappings`, by name.
    static func readMap(_ text: String, prefix: String) throws -> [String: UInt32] {
        guard let start = text.range(of: "kPPCFuncMappings[] = {"), let end = text.range(of: "{ 0, nullptr }", range: start.upperBound..<text.endIndex) else {
            throw AppError(title: "The function map could not be read", explanation: "The generated code has no complete kPPCFuncMappings table.", suggestion: "Generate the code again.")
        }
        var result: [String: UInt32] = [:]
        for line in text[start.upperBound..<end.lowerBound].split(separator: "\n") {
            let parts = line.split(whereSeparator: { " \t{},".contains($0) })
            guard parts.count == 2, let address = UInt32(hexAddress: String(parts[0])) else { continue }
            result[name(String(parts[1]), without: prefix)] = address
        }
        return result
    }

    private static func name(_ name: String, without prefix: String) -> String {
        !prefix.isEmpty && name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name
    }

    /// The 20 bytes of `.section_digest`. ReXGlue writes zeros when the executable has none.
    private static func digest(in folder: URL, map: String) -> String? {
        var texts = [map]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix("_image.h") {
            if let text = try? String(contentsOf: folder.appending(path: name), encoding: .utf8) { texts.append(text) }
        }
        for text in texts {
            guard let match = text.firstMatch(of: /section_digest = \{([^}]*)\}/) else { continue }
            let bytes = match.1.split(whereSeparator: { ", \n\t".contains($0) }).compactMap { UInt8($0.dropFirst(2), radix: 16) }
            if bytes.count == 20, bytes.contains(where: { $0 != 0 }) { return bytes.map { String(format: "%02x", $0) }.joined() }
        }
        return nil
    }

    // MARK: Bodies

    struct ScannedFunction: Sendable {
        var name: String
        var file: String
        var firstLine: Int
        var lastLine = 0
        var instructions = 0
        var calls: Set<String> = []
        var unresolved: [String] = []
        var untranslated: [String] = []
        var digest = ""
        /// It has a branch to a place where ReXGlue found no code.
        var losesItsWay = false
        /// Where such a branch leads when that is a little further ahead.
        var partsAhead: Set<UInt32> = []
        /// Places it jumps to that are not in its body.
        var missingLabels: [UInt32] = []
    }

    /// Finds the functions in one generated file. It works on bytes, because a large game has hundreds of megabytes of them.
    static func scan(_ data: Data, file: String, prefix: String = "") throws -> [ScannedFunction] {
        let define = Array("DEFINE_REX_FUNC(".utf8), instruction = Array("\t// ".utf8), notTranslated = Array("\t// UNIMPLEMENTED: ".utf8), call = Array("(ctx, base)".utf8)
        let fatal = Array("REXCPU_FATAL(\"Unresolved call ".utf8), unknown = Array("REX_UNIMPLEMENTED(".utf8)
        let lostBranch = Array("REXCPU_FATAL(\"Unresolved branch ".utf8), outside = Array(" outside function */".utf8)
        let jump = Array("goto loc_".utf8), label = Array("loc_".utf8)
        var result: [ScannedFunction] = []
        func partAhead(_ line: String) -> UInt32? {
            guard let match = line.firstMatch(of: /from (0x[0-9A-F]+) to (0x[0-9A-F]+)/), let from = UInt32(hexAddress: String(match.1)), let to = UInt32(hexAddress: String(match.2)) else { return nil }
            return to > from && to - from <= 0x1000 ? to : nil
        }
        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let base = buffer.baseAddress else { return }
            func starts(_ start: Int, _ end: Int, _ pattern: [UInt8]) -> Bool { end - start >= pattern.count && memcmp(base + start, pattern, pattern.count) == 0 }
            func find(_ start: Int, _ end: Int, _ pattern: [UInt8]) -> Int? { memmem(base + start, end - start, pattern, pattern.count).map { UnsafeRawPointer($0) - base } }
            func text(_ start: Int, _ end: Int) -> String { String(decoding: buffer[start..<end], as: UTF8.self) }
            func isNamePart(_ byte: UInt8) -> Bool { byte == 95 || (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) }

            func address(_ start: Int, _ end: Int) -> UInt32? {
                var stop = start
                while stop < end, isNamePart(buffer[stop]) { stop += 1 }
                return UInt32(text(start, stop), radix: 16)
            }

            var jumps: Set<UInt32> = [], labels: Set<UInt32> = []
            var current: ScannedFunction?, bodyStart = 0, position = 0, line = 0
            while position < buffer.count {
                line += 1
                if line % 50_000 == 0 { try Task.checkCancellation() }
                let end = memchr(base + position, 10, buffer.count - position).map { UnsafeRawPointer($0) - base } ?? buffer.count
                defer { position = end + 1 }
                if starts(position, end, define) {
                    let nameStart = position + define.count
                    guard let close = memchr(base + nameStart, 41, end - nameStart).map({ UnsafeRawPointer($0) - base }) else { continue }
                    current = ScannedFunction(name: name(text(nameStart, close), without: prefix), file: file, firstLine: line)
                    bodyStart = end
                    jumps = []
                    labels = []
                    continue
                }
                guard current != nil, end > position else { continue }
                if buffer[position] == 125 { // }
                    current!.lastLine = line
                    current!.digest = SHA256.hash(data: UnsafeRawBufferPointer(rebasing: buffer[bodyStart..<position])).prefix(12).map { String(format: "%02x", $0) }.joined()
                    current!.missingLabels = jumps.subtracting(labels).sorted()
                    result.append(current!)
                    current = nil
                } else if starts(position, end, instruction) {
                    if !starts(position, end, notTranslated) { current!.instructions += 1 }
                } else if starts(position, end, label) {
                    if let place = address(position + label.count, end) { labels.insert(place) }
                } else if let start = find(position, end, jump) {
                    if let place = address(start + jump.count, end) { jumps.insert(place) }
                } else if let callEnd = find(position, end, call) {
                    var nameStart = callEnd
                    while nameStart > position, isNamePart(buffer[nameStart - 1]) { nameStart -= 1 }
                    if nameStart < callEnd { current!.calls.insert(name(text(nameStart, callEnd), without: prefix)) }
                } else if find(position, end, fatal) != nil {
                    if let match = text(position, end).firstMatch(of: /to (0x[0-9A-F]+)/) { current!.unresolved.append(String(match.1)) }
                    current!.losesItsWay = true
                    if let part = partAhead(text(position, end)) { current!.partsAhead.insert(part) }
                } else if find(position, end, lostBranch) != nil || find(position, end, outside) != nil {
                    current!.losesItsWay = true
                    if let part = partAhead(text(position, end)) { current!.partsAhead.insert(part) }
                } else if find(position, end, unknown) != nil {
                    if let match = text(position, end).firstMatch(of: /"([^"]+)"/) { current!.untranslated.append(String(match.1)) }
                }
            }
        }
        return result
    }
}
