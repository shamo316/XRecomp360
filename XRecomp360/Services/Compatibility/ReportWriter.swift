import Foundation

public enum ReportFormat: String, CaseIterable, Sendable, Identifiable {
    case markdown, csv
    public var id: String { rawValue }
    public var title: String { self == .markdown ? "Markdown" : "CSV" }
    public var fileExtension: String { self == .markdown ? "md" : "csv" }
}

public enum ReportKind: String, CaseIterable, Sendable, Identifiable {
    case analysis, missing
    public var id: String { rawValue }
    public var title: String { self == .analysis ? "Analysis report" : "Missing functions report" }
}

/// What a report is made of.
public struct ReportContent: Sendable {
    public var project: Project
    public var facts: ProjectFacts
    public var categories: [CategoryReport]
    /// The functions of each module, by module id.
    public var entries: [Int64: [FunctionEntry]]
    public var createdAt: Date

    public init(project: Project, facts: ProjectFacts, categories: [CategoryReport], entries: [Int64: [FunctionEntry]], createdAt: Date = .now) {
        self.project = project
        self.facts = facts
        self.categories = categories
        self.entries = entries
        self.createdAt = createdAt
    }
}

/// Reports hold names, addresses and counts. They never hold game code, and no paths of this Mac.
public enum ReportWriter {
    public static func write(_ kind: ReportKind, as format: ReportFormat, _ content: ReportContent) -> String {
        switch (kind, format) {
        case (.analysis, .markdown): analysis(content)
        case (.analysis, .csv): csv(analysisRows(content))
        case (.missing, .markdown): missing(content)
        case (.missing, .csv): csv(missingRows(content))
        }
    }

    private static func modules(_ content: ReportContent) -> [(title: String, module: GameModule)] {
        content.facts.releases.flatMap { release in
            release.modules.map { (content.facts.releases.count > 1 ? release.name : $0.name, $0) }
        }
    }

    private static func head(_ kind: ReportKind, _ content: ReportContent) -> [String] {
        ["# \(kind.title): \(cell(content.project.displayName))", "",
         "Title ID \(modules(content).lazy.compactMap(\.module.info?.titleID).first ?? "not known").", "",
         "Made by XRecomp360 on \(Timestamp.string(from: content.createdAt)) with ReXGlue \(content.project.sdkVersion ?? "(no version chosen)")" + (content.project.sdkCommit.map { ", commit \($0)" } ?? "") + ".", ""]
    }

    // MARK: Analysis

    private static func analysis(_ content: ReportContent) -> String {
        var lines = head(.analysis, content)
        for (title, module) in modules(content) {
            lines += ["## \(title)", ""]
            guard let info = module.info else {
                lines += ["The executable has not been read yet.", ""]
                continue
            }
            lines += table(["Property", "Value"], [
                ["File", info.path], ["Size", "\(info.byteCount) bytes"], ["SHA-256", info.sha256], ["Section digest", info.sectionDigest ?? "None in the header"], ["Title ID", info.titleID ?? "None"],
                ["Media ID", info.mediaID ?? "None"], ["Version", info.version ?? "None"], ["Load address", info.loadAddress.hexAddress], ["Image size", "\(info.imageSize) bytes"], ["Entry point", info.entryPoint.hexAddress],
            ])
            lines += ["### Sections", ""] + table(["Name", "Address", "Size", "Access"], info.sections.map { [$0.name, $0.address.hexAddress, "\($0.size)", access($0)] })
            lines += ["### Imports", ""]
            for library in info.imports {
                lines += ["\(cell(library.library)), version \(library.version)", ""]
                lines += table(["Ordinal", "Name", "In the SDK"], library.functions.map { ["\($0.ordinal)", $0.name ?? "Unknown", library.isKernel ? describe($0.name.map(content.facts.state(ofImport:)) ?? .missing) : "Module of the game"] })
            }
            lines += ["### Exports", ""]
            lines += info.exports.isEmpty ? ["None.", ""] : table(["Ordinal", "Name", "Address"], info.exports.map { ["\($0.ordinal)", $0.name ?? "None", $0.address.hexAddress] })
            lines += ["### Functions", ""]
            if let entries = content.entries[module.id], let summary = module.functions {
                lines += ["\(summary.count) functions. Codegen counted \(summary.reported).", ""]
                lines += table(["Status", "Functions", "Meaning"], FunctionStatus.allCases.map { status in [status.title, "\(entries.count { $0.statuses.contains(status) })", status.meaning] })
                lines += ["A function can have several statuses.", ""]
            } else {
                lines += ["No code has been generated yet.", ""]
            }
            if !info.warnings.isEmpty { lines += ["### Warnings", ""] + info.warnings.map { "- \(cell($0))" } + [""] }
        }
        lines += ["## Compatibility", ""] + table(["Category", "Status", "Imported", "With code", "Missing"], content.categories.map {
            [$0.category.title, $0.status.title, "\($0.imports.count)", "\($0.withCode.count)", "\($0.missing.count)"]
        })
        lines += ["“With code” means that the SDK or the project has an implementation. It does not mean that it was tested.", ""]
        return lines.joined(separator: "\n")
    }

    private static func analysisRows(_ content: ReportContent) -> [[String]] {
        var rows = [["module", "kind", "address", "name", "library", "ordinal", "size_bytes", "status", "source_file", "imports", "detail"]]
        for (title, module) in modules(content) {
            if let info = module.info {
                for section in info.sections { rows.append([title, "section", section.address.hexAddress, section.name, "", "", "\(section.size)", "", "", "", access(section)]) }
                for library in info.imports {
                    for item in library.functions { rows.append([title, "import", item.thunk?.hexAddress ?? item.slot?.hexAddress ?? "", item.name ?? "", library.library, "\(item.ordinal)", "", describe(item.name.map(content.facts.state(ofImport:)) ?? .missing), "", "", ""]) }
                }
                for item in info.exports { rows.append([title, "export", item.address.hexAddress, item.name ?? "", "", "\(item.ordinal)", "", "", "", "", ""]) }
            }
            for entry in content.entries[module.id] ?? [] {
                rows.append([title, "function", entry.function.address.hexAddress, entry.function.name, "", "", entry.function.byteCount.map(String.init) ?? "", FunctionStatus.allCases.filter(entry.statuses.contains).map(\.title).joined(separator: "; "),
                             entry.function.file ?? "", entry.function.imports.joined(separator: "; "), (entry.problems + [entry.note].compactMap(\.self)).joined(separator: "; ")])
            }
        }
        return rows
    }

    // MARK: Missing functions

    private static func missing(_ content: ReportContent) -> String {
        var lines = head(.missing, content)
        let imports = content.categories.flatMap(\.missing)
        lines += ["## Console functions without an implementation", ""]
        if content.facts.releases.allSatisfy({ $0.modules.allSatisfy { $0.info == nil } }) {
            lines += ["The executable has not been read yet.", ""]
        } else if content.facts.exports == nil {
            lines += ["XRecomp360 has no list of exports for this ReXGlue version, so this is not known.", ""]
        } else if imports.isEmpty {
            lines += ["None. This does not mean that the others were tested.", ""]
        } else {
            lines += table(["Name", "Library", "Ordinal", "Category", "In the SDK", "Functions that call it", "Notes"], imports.map {
                [$0.name, $0.library, "\($0.ordinal)", $0.category.title, describe($0.state), $0.callers.map(String.init) ?? "Not known", $0.note ?? ""]
            })
        }
        lines += ["## Functions that need an implementation or failed", ""]
        for (title, module) in modules(content) {
            lines += ["### \(title)", ""]
            guard let entries = content.entries[module.id], module.functions != nil else {
                lines += ["No code has been generated yet.", ""]
                continue
            }
            let open = entries.filter(isOpen)
            lines += open.isEmpty ? ["None.", ""] : table(["Address", "Name", "Status", "Problem", "Notes"], open.map { [$0.function.address.hexAddress, $0.function.name, $0.primary.title, $0.problems.joined(separator: "; "), $0.note ?? ""] })
        }
        return lines.joined(separator: "\n")
    }

    private static func missingRows(_ content: ReportContent) -> [[String]] {
        var rows = [["kind", "module", "name", "address", "library", "ordinal", "category", "status", "problem", "calling_functions", "notes"]]
        for item in content.categories.flatMap(\.missing) {
            rows.append(["import", item.modules.joined(separator: "; "), item.name, "", item.library, "\(item.ordinal)", item.category.title, describe(item.state), "", item.callers.map(String.init) ?? "", item.note ?? ""])
        }
        for (title, module) in modules(content) {
            for entry in (content.entries[module.id] ?? []).filter(isOpen) {
                rows.append(["function", title, entry.function.name, entry.function.address.hexAddress, "", "", "", entry.primary.title, entry.problems.joined(separator: "; "), "", entry.note ?? ""])
            }
        }
        return rows
    }

    private static func isOpen(_ entry: FunctionEntry) -> Bool { entry.statuses.contains(.needsImplementation) || entry.statuses.contains(.failed) }

    // MARK: Text

    public static func describe(_ state: ExportState) -> String {
        switch state {
        case .code: "Has code"
        case .stub: "Stub"
        case .variable: "Variable"
        case .missing: "Not in the SDK"
        case .unknown: "Not known"
        }
    }

    private static func access(_ section: ExecutableInfo.Section) -> String {
        (["read"] + (section.writable ? ["write"] : []) + (section.executable ? ["execute"] : [])).joined(separator: ", ")
    }

    private static func table(_ header: [String], _ rows: [[String]]) -> [String] {
        func line(_ cells: [String]) -> String { "| " + cells.map(cell).joined(separator: " | ") + " |" }
        return [line(header), "|" + header.map { _ in "---|" }.joined()] + rows.map(line) + [""]
    }

    private static func cell(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "<", with: "&lt;").split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    private static func csv(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { field in
                // A spreadsheet would run a field that starts like a formula.
                let text = field.first.map { "=+-@\t\r".contains($0) } == true ? "'" + field : field
                return text.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
            }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
    }
}
