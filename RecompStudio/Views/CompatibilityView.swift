import RecompStudioCore
import SwiftUI

/// Which console functions a game uses, what the SDK has for them, and what people tested.
struct CompatibilityView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: CompatibilityCategory? = .kernel

    var body: some View {
        let analyzer = model.analyzer
        if analyzer.project == nil {
            NoProjectView(symbol: "checklist")
        } else if let snapshot = analyzer.snapshot {
            HSplitView {
                List(snapshot.categories, selection: $selection) { report in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(report.category.title)
                        StatusBadge(text: report.status.title, tone: report.status.tone).font(.callout)
                    }
                    .padding(.vertical, 2)
                    .tag(report.category)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("compatibility.\(report.category.rawValue)")
                }
                .frame(minWidth: 190, idealWidth: 230, maxWidth: 300)
                if let report = snapshot.categories.first(where: { $0.category == selection }) {
                    CategoryView(report: report, snapshot: snapshot).id(report.category).frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView("Choose a Category", systemImage: "checklist").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task { analyzer.reload() }
        } else {
            ProgressView("Reading the analysis").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct CategoryView: View {
    let report: CategoryReport
    let snapshot: AnalysisSnapshot
    @Environment(AppModel.self) private var model
    @State private var selection: String?

    private var analyzer: AnalyzerModel { model.analyzer }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(report.category.title).font(.title2.weight(.semibold))
                    StatusBadge(text: report.status.title, tone: report.status.tone)
                    if wasRead { Text("^[\(report.imports.count) imported console function](inflect: true), \(report.missing.count) without an implementation.") }
                    Text(explanation).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if report.status == .unknown, !wasRead {
                    NotReadView().frame(maxWidth: .infinity)
                } else {
                    imports("Missing Functions", report.missing, "Nothing that the game imports here is missing from the SDK.")
                    imports("Functions with Code", report.withCode, "None.")
                    let unknown = report.imports.filter { !$0.isMissing && $0.state == .unknown }
                    if !unknown.isEmpty { imports("Not Known", unknown, "") }
                }
                EvidenceList(evidence: report.evidence, digest: snapshot.facts.sdkVersion ?? "") {
                    analyzer.sheet = .test(.category(report.category), title: report.category.title, digest: snapshot.facts.sdkVersion ?? "")
                }
                NoteEditor(title: "Known Limitations", text: report.limitations, isDisabled: analyzer.isBusy) { analyzer.setNote($0, on: .limitation(report.category)) }.id("l\(report.limitations ?? "")")
                NoteEditor(title: "Development Notes", text: report.note, isDisabled: analyzer.isBusy) { analyzer.setNote($0, on: .category(report.category)) }.id("n\(report.note ?? "")")
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var wasRead: Bool { snapshot.modules.contains { $0.info != nil } }

    private var explanation: String {
        let source = snapshot.facts.exports.map { "Compared with the source of ReXGlue \($0.version), commit \($0.commit.prefix(8))." } ?? "XRecomp360 has no list of functions for this ReXGlue version, so what is missing is not known."
        return "\(wasRead ? source + " " : "")That a function has code does not mean that it was tested."
    }

    private func imports(_ title: String, _ items: [ImportUse], _ empty: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(title) (\(items.count))").font(.headline)
            if items.isEmpty { Text(empty).foregroundStyle(.secondary) }
            ForEach(items) { item in
                DisclosureGroup(isExpanded: Binding(get: { selection == item.id }, set: { selection = $0 ? item.id : nil })) {
                    details(item)
                } label: {
                    HStack(spacing: 10) {
                        Text(item.name)
                        Text(ReportWriter.describe(item.state)).font(.callout).foregroundStyle(item.isMissing ? .orange : .secondary)
                        if item.implementation != nil { Text(item.implementation?.isStub == true ? "Own stub" : "Own code").font(.callout).foregroundStyle(.secondary) }
                        if let passed = item.testPassed { StatusBadge(text: passed ? "Test passed" : "Failed test", tone: passed ? .good : .error).font(.callout) }
                        Spacer(minLength: 0)
                        if let callers = item.callers { Text("^[\(callers) function](inflect: true)").font(.callout).foregroundStyle(.secondary).help("Functions that call it directly") }
                    }
                    .contentShape(.rect)
                    .onTapGesture { selection = selection == item.id ? nil : item.id }
                }
            }
        }
    }

    private func details(_ item: ImportUse) -> some View {
        let digest = snapshot.facts.importDigest(item.name)
        return VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 4) {
                row("Library", "\(item.library), ordinal \(item.ordinal)")
                row("Used by", item.modules.joined(separator: ", "))
                if let file = item.sdkFile { row("Source in ReXGlue", file) }
                if let own = item.implementation { row("Own code", "\(own.file.lastPathComponent), line \(own.line)") }
                if !item.testedElsewhere.isEmpty { row("Hint", "A test passed in \(item.testedElsewhere.joined(separator: ", ")). This does not count for this game.") }
            }
            EvidenceList(evidence: item.evidence, digest: digest) { analyzer.sheet = .test(.import(item.name), title: item.name, digest: digest) }
            NoteEditor(title: "Notes", text: item.note, isDisabled: analyzer.isBusy) { analyzer.setNote($0, on: .import(item.name)) }.id(item.note)
        }
        .textSelection(.enabled)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension CategoryStatus {
    var tone: StatusBadge.Tone {
        switch self {
        case .unknown, .notUsed, .untested: .neutral
        case .failed: .error
        case .needsWork: .warning
        case .tested: .good
        }
    }
}
