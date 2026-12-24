import RecompStudioCore
import SwiftUI

struct FunctionsPane: View {
    let module: GameModule
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var analyzer = model.analyzer
        if module.functions == nil {
            ContentUnavailableView {
                Label("No Function List Yet", systemImage: "function")
            } description: {
                Text(module.info == nil ? "The executable has to be read first. Then the list comes from the code that ReXGlue generates." : "The list comes from the code that ReXGlue generates for this executable.")
            } actions: {
                Button("Open Recompiler") { model.section = .recompiler }
            }
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    TextField("Search address or name", text: $analyzer.search).textFieldStyle(.roundedBorder).frame(maxWidth: 240).accessibilityIdentifier("analyzer.search")
                    Picker("Status", selection: $analyzer.status) {
                        Text("All statuses").tag(FunctionStatus?.none)
                        ForEach(FunctionStatus.allCases) { status in Text("\(status.title) (\((analyzer.statusCounts[status] ?? 0).formatted()))").tag(FunctionStatus?.some(status)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("analyzer.status")
                    Text("\(analyzer.rows.count.formatted()) of \((analyzer.entries?.count ?? 0).formatted()) functions").foregroundStyle(.secondary).monospacedDigit().accessibilityIdentifier("analyzer.shown")
                    Spacer()
                }
                .padding(10)
                Divider()
                ForEach(lostHooks, id: \.name) { hook in
                    WarningPanel(message: "The hook \(hook.name) for \(hook.address.hexAddress) is not in the project sources any more.") { Button("Forget It") { analyzer.forget(hook) }.disabled(analyzer.isBusy) }.padding([.horizontal, .top], 10)
                }
                HSplitView {
                    FunctionTable(rows: analyzer.rows, version: analyzer.rowsVersion, module: analyzer.snapshot?.title(of: module) ?? module.name, sort: $analyzer.sort, selection: $analyzer.selectedFunction)
                        .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                    if let entry = analyzer.selectedEntry {
                        FunctionInspector(entry: entry, module: module).id(entry.id).frame(minWidth: 260, idealWidth: 330, maxWidth: 480, maxHeight: .infinity)
                    }
                }
            }
        }
    }

    private var lostHooks: [HookRecord] { model.analyzer.snapshot?.facts.lostHooks.filter { $0.moduleID == module.id } ?? [] }
}

private struct FunctionInspector: View {
    let entry: FunctionEntry
    let module: GameModule
    @Environment(AppModel.self) private var model

    private var analyzer: AnalyzerModel { model.analyzer }
    private var isBlocked: Bool { analyzer.isBusy || model.recompiler.isBusy }
    private var subject: Subject { .function(entry.id, module: module.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.function.name).font(.title3.weight(.semibold)).accessibilityIdentifier("function.name")
                    Text(entry.function.address.hexAddress + (entry.function.byteCount.map { ", \($0) bytes" } ?? "")).monospaced().foregroundStyle(.secondary)
                    if let file = entry.function.file { Text(file + (entry.function.firstLine.map { ", line \($0)" } ?? "")).font(.callout).foregroundStyle(.secondary) }
                }
                ForEach(entry.problems, id: \.self) { WarningPanel(message: $0) }
                part("Status") {
                    ForEach(FunctionStatus.allCases.filter(entry.statuses.contains)) { status in
                        VStack(alignment: .leading, spacing: 1) {
                            StatusBadge(text: status.title, tone: status.tone)
                            Text(status.meaning).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                part("Own Code") {
                    if let hook = entry.hook {
                        Text("\(hook.name) in \(hook.file.lastPathComponent), line \(hook.line)")
                        Text(hook.callsOriginal ? "It also runs the original." : "It replaces the original.").font(.callout).foregroundStyle(.secondary)
                        Button("Open File") { model.open(hook.file) }
                    } else if module.isDLL {
                        Text("The ReXGlue documentation describes no hooks for DLL modules.").foregroundStyle(.secondary)
                    } else {
                        Button("Create Hook…") { analyzer.sheet = .hook(entry) }.accessibilityIdentifier("function.hook").disabled(isBlocked)
                    }
                    if analyzer.managesFiles {
                        Button("Name or Size…") {
                            analyzer.sheet = .hint(analyzer.hints.first { $0.address == entry.id } ?? FunctionHint(address: entry.id, name: entry.function.hasOwnName && entry.function.name != "xstart" ? entry.function.name : nil))
                        }
                        .disabled(isBlocked)
                    }
                }
                NoteEditor(title: "Notes", text: entry.note, isDisabled: analyzer.isBusy) { analyzer.setNote($0, on: subject) }.id(entry.note)
                EvidenceList(evidence: entry.evidence, digest: entry.codeDigest) { analyzer.sheet = .test(subject, title: entry.function.name, digest: entry.codeDigest) }
                if !entry.function.imports.isEmpty { part("Calls to the Console") { ForEach(entry.function.imports, id: \.self) { Text($0) } } }
                links("Calls", analyzer.callees)
                links("Called By", analyzer.callers)
            }
            .textSelection(.enabled)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func part<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            content()
        }
    }

    @ViewBuilder private func links(_ title: String, _ addresses: [UInt32]) -> some View {
        if !addresses.isEmpty {
            part("\(title) (\(addresses.count.formatted()))") {
                ForEach(addresses.prefix(50), id: \.self) { address in
                    Button(analyzer.name(of: address)) { analyzer.show(function: address) }.buttonStyle(.link)
                }
                if addresses.count > 50 { Text("\(addresses.count - 50) more are not shown.").font(.callout).foregroundStyle(.secondary) }
            }
        }
    }
}

/// A note that is saved with a button, so that nothing is lost or written halfway.
struct NoteEditor: View {
    let title: String
    let text: String?
    let isDisabled: Bool
    let save: (String) -> Void
    @State private var draft: String

    init(title: String, text: String?, isDisabled: Bool, save: @escaping (String) -> Void) {
        (self.title, self.text, self.isDisabled, self.save) = (title, text, isDisabled, save)
        _draft = State(initialValue: text ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            TextEditor(text: $draft).font(.body).frame(height: 64).padding(4).background(.background, in: .rect(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).stroke(.separator) }
                .accessibilityLabel(title)
            if draft != text ?? "" {
                HStack {
                    Button("Save Note") { save(draft) }.disabled(isDisabled)
                    Button("Revert") { draft = text ?? "" }
                }
            }
        }
    }
}

struct EvidenceList: View {
    let evidence: [Evidence]
    let digest: String
    let add: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Test Results").font(.headline)
            if evidence.isEmpty { Text("None. That it builds does not show that it works.").font(.callout).foregroundStyle(.secondary) }
            ForEach(evidence.reversed()) { item in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        StatusBadge(text: item.passed ? "Passed" : "Failed", tone: item.codeDigest != digest ? .neutral : item.passed ? .good : .error)
                        Text(item.method)
                        if !item.result.isEmpty { Text(item.result) }
                        Text("\(item.at.formatted(date: .abbreviated, time: .shortened)), ReXGlue \(item.sdkVersion ?? "not known")" + (item.codeDigest != digest ? ". For earlier code, so it does not count now." : "")).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remove") { model.analyzer.remove(item) }.disabled(model.analyzer.isBusy)
                }
            }
            Button("Record Test…", action: add).disabled(model.analyzer.isBusy || model.recompiler.isBusy)
        }
    }
}
