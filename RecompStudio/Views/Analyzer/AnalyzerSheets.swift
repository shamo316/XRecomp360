import RecompStudioCore
import SwiftUI

struct AnalyzerSheet: View {
    let sheet: AnalyzerModel.Sheet
    let analyzer: AnalyzerModel

    var body: some View {
        switch sheet {
        case .hint(let hint): HintSheet(analyzer: analyzer, hint: hint)
        case .hook(let entry): HookSheet(analyzer: analyzer, entry: entry)
        case .test(let subject, let title, let digest): TestSheet(analyzer: analyzer, subject: subject, title: title, digest: digest)
        case .module: ModuleSheet(analyzer: analyzer)
        case .release: ReleaseSheet(analyzer: analyzer)
        case .profile(let proposal): ProfileSheet(analyzer: analyzer, proposal: proposal)
        case .exportProfile: ExportProfileSheet(analyzer: analyzer)
        }
    }
}

/// A form that stays open and shows the problem when its action does not work.
private struct SheetForm<Content: View>: View {
    let title: String
    let action: String
    let isReady: Bool
    var height: CGFloat = 420
    let run: () async -> AppError?
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    @State private var error: AppError?
    @State private var isRunning = false

    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.title3.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading).padding([.horizontal, .top], 20)
            Form { content }.formStyle(.grouped).disabled(isRunning)
            if let error { WarningPanel(error: error).padding(.horizontal, 16).padding(.bottom, 10) }
            Divider()
            HStack {
                if isRunning { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(isRunning)
                Button(action) {
                    isRunning = true
                    error = nil
                    Task {
                        error = await run()
                        isRunning = false
                        if error == nil { dismiss() }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning || !isReady)
                .accessibilityIdentifier("sheet.action")
            }
            .padding(16)
        }
        .frame(width: 560, height: height)
        .interactiveDismissDisabled(isRunning)
    }
}

private struct HintSheet: View {
    let analyzer: AnalyzerModel
    let hint: FunctionHint?
    @State private var address: String
    @State private var name: String
    @State private var size: String
    @State private var reason: String
    @State private var module: Int64?

    init(analyzer: AnalyzerModel, hint: FunctionHint?) {
        self.analyzer = analyzer
        self.hint = hint
        _address = State(initialValue: hint?.address.hexAddress ?? "")
        _name = State(initialValue: hint?.name ?? "")
        _size = State(initialValue: hint?.size.map(String.init) ?? "")
        _reason = State(initialValue: hint?.reason ?? "")
        _module = State(initialValue: analyzer.module?.id)
    }

    private var bytes: Int? { size.lowercased().hasPrefix("0x") ? Int(size.dropFirst(2), radix: 16) : Int(size) }

    var body: some View {
        SheetForm(title: "Function Hint", action: "Save", isReady: UInt32(hexAddress: address) != nil && module != nil && (size.isEmpty || bytes != nil)) {
            guard let value = UInt32(hexAddress: address), let module else { return nil }
            // A hint that a person changed is their own from now on.
            return await analyzer.save(FunctionHint(address: value, name: name.isEmpty ? nil : name, size: bytes, reason: reason), module: module)
        } content: {
            if let snapshot = analyzer.snapshot, snapshot.modules.count > 1 {
                Picker("Executable", selection: $module) { ForEach(snapshot.modules) { Text(snapshot.title(of: $0)).tag(Int64?.some($0.id)) } }
            }
            TextField("Address", text: $address, prompt: Text(verbatim: "0x…")).disabled(hint != nil).accessibilityIdentifier("hint.address")
            TextField("Name", text: $name, prompt: Text("Optional")).accessibilityIdentifier("hint.name")
            TextField("Size in bytes", text: $size, prompt: Text("Optional, ReXGlue finds it"))
            TextField("Reason", text: $reason, prompt: Text("Where you know this from"), axis: .vertical)
            Text("The hint goes into the config folder of the project. Generate the code again to use it.").foregroundStyle(.secondary)
        }
    }
}

private struct HookSheet: View {
    let analyzer: AnalyzerModel
    let entry: FunctionEntry
    @State private var template = HookTemplate.around
    @State private var name: String
    @State private var value = "0"
    @State private var address: String

    init(analyzer: AnalyzerModel, entry: FunctionEntry) {
        self.analyzer = analyzer
        self.entry = entry
        _name = State(initialValue: entry.function.name)
        _address = State(initialValue: entry.function.address.hexAddress)
    }

    private var number: UInt32? { value.lowercased().hasPrefix("0x") ? UInt32(value.dropFirst(2), radix: 16) : UInt32(value) }
    private var instruction: UInt32? { UInt32(hexAddress: address) }
    private var hookName: String { template == .middle && name == entry.function.name ? "At_" + String(address.replacingOccurrences(of: "0x", with: "")) : name }

    var body: some View {
        SheetForm(title: "Hook for \(entry.function.name)", action: "Create Hook", isReady: !name.isEmpty && (template != .returnValue || number != nil) && (template != .middle || instruction != nil), height: 580) {
            await analyzer.createHook(template, for: entry, name: hookName, value: number ?? 0, address: template == .middle ? instruction : nil)
        } content: {
            Picker("Kind", selection: $template) { ForEach(HookTemplate.allCases) { Text($0.title).tag($0) } }.accessibilityIdentifier("hook.kind")
            Text(template.explanation).foregroundStyle(.secondary)
            if template == .middle {
                TextField("Instruction address", text: $address)
            } else {
                TextField("Function name", text: $name).disabled(!analyzer.managesFiles).accessibilityIdentifier("hook.name")
                if name != entry.function.name { Text("The function gets this name with the next Generate. Generate before you build.").foregroundStyle(.secondary) }
            }
            if template == .returnValue { TextField("Value", text: $value) }
            Section("Code that is added to src") {
                ScrollView([.horizontal, .vertical]) {
                    Text(template.code(name: hookName, value: number ?? 0, address: instruction ?? entry.id)).font(.callout.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 130)
            }
        }
    }
}

private struct TestSheet: View {
    let analyzer: AnalyzerModel
    let subject: Subject
    let title: String
    let digest: String
    @State private var draft = EvidenceDraft()

    var body: some View {
        SheetForm(title: "Test Result for \(title)", action: "Record", isReady: !draft.method.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            await analyzer.addTest(draft, on: subject, digest: digest)
        } content: {
            Picker("Result", selection: $draft.passed) {
                Text("Passed").tag(true)
                Text("Failed").tag(false)
            }
            .pickerStyle(.segmented)
            TextField("How it was tested", text: $draft.method, prompt: Text("What you ran and what you looked at"), axis: .vertical).accessibilityIdentifier("test.method")
            TextField("What happened", text: $draft.result, prompt: Text("Optional"), axis: .vertical)
            Text("The result counts for the last build and exactly this code. It stops counting when the code changes.").foregroundStyle(.secondary)
        }
    }
}

private struct ModuleSheet: View {
    let analyzer: AnalyzerModel
    @State private var files: [ExecutableFile]?
    @State private var problem: String?
    @State private var selection: String?

    var body: some View {
        SheetForm(title: "Add DLL Module", action: "Add", isReady: selection != nil) {
            guard let file = files?.first(where: { $0.path == selection }) else { return nil }
            return await analyzer.addModule(file)
        } content: {
            Text("Some games keep part of their code in DLL files. Add one when the game loads it. Its code is then generated and built with the project.").foregroundStyle(.secondary)
            if let problem {
                WarningPanel(message: problem, isError: true)
            } else if let files {
                if files.isEmpty { Text("The game has no other executables.") } else {
                    Picker("Executable", selection: $selection) {
                        Text("Choose one").tag(String?.none)
                        ForEach(files) { Text("\($0.path), \($0.byteCount.formatted(.byteCount(style: .file)))").tag(String?.some($0.path)) }
                    }
                }
            } else {
                ProgressView("Looking for executables in the game")
            }
        }
        .task {
            do { files = try await analyzer.otherExecutables() } catch { problem = (error as? AppError)?.explanation ?? error.localizedDescription }
        }
    }
}

private struct ReleaseSheet: View {
    let analyzer: AnalyzerModel
    @State private var file: URL?
    @State private var entrypoint = "default.xex"
    @State private var name = ""
    @State private var mainName = ""

    private var isFirst: Bool { analyzer.snapshot?.facts.releases.count == 1 }

    var body: some View {
        SheetForm(title: "Add Release", action: "Add", isReady: file != nil && !name.isEmpty && !entrypoint.isEmpty && (!isFirst || !mainName.isEmpty), height: 500) {
            guard let file else { return nil }
            return await analyzer.addRelease(name, mainName: isFirst ? mainName : nil, file: file, entrypoint: entrypoint)
        } content: {
            Text("Add another release of the same game, such as one for another region. One program then runs with the files of each.").foregroundStyle(.secondary)
            PathField(title: "Game", url: file) {
                Task {
                    guard let url = await FilePicker.gameSource(start: file?.deletingLastPathComponent()) else { return }
                    file = url
                    entrypoint = (try? GameSourceDetector.detect(url))?.defaultEntrypoint ?? entrypoint
                }
            }
            TextField("Executable", text: $entrypoint)
            TextField("Name of this release", text: $name, prompt: Text("Such as japan"))
            if isFirst {
                TextField("Name of the first release", text: $mainName, prompt: Text("Such as europe"))
                Text("With the next Generate, XRecomp360 changes the manifest, CMakeLists.txt, main.cpp and the hook file for several releases. It keeps the earlier files in the backups folder of the project.").foregroundStyle(.secondary)
            }
        }
    }
}

private struct ProfileSheet: View {
    let analyzer: AnalyzerModel
    let proposal: ProfileProposal

    var body: some View {
        SheetForm(title: "Apply Profile", action: "Apply", isReady: true, height: 600) {
            await analyzer.apply(proposal)
        } content: {
            Section { ProfileText(profile: proposal.profile) }
            if !proposal.isTestedWithSDK { WarningPanel(message: "The profile was not tested with the ReXGlue version of this project. ReXGlue may already find these functions by itself.") }
            Section("Hints that will be added (\(proposal.hints.count))") {
                ForEach(proposal.hints) { hint in row(hint) }
                if proposal.hints.isEmpty { Text("None") }
            }
            if !proposal.kept.isEmpty { Section("Left as they are in the project (\(proposal.kept.count))") { ForEach(proposal.kept) { hint in row(hint) } } }
        }
    }

    private func row(_ hint: FunctionHint) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(hint.address.hexAddress + (hint.name.map { "  \($0)" } ?? "") + (hint.size.map { "  \($0) bytes" } ?? "")).monospaced()
            if !hint.reason.isEmpty { Text(hint.reason).font(.callout).foregroundStyle(.secondary) }
        }
    }
}

private struct ExportProfileSheet: View {
    let analyzer: AnalyzerModel
    @State private var name = ""
    @State private var author = ""
    @State private var licence = ""

    var body: some View {
        SheetForm(title: "Export Profile", action: "Export…", isReady: ![name, author, licence].contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            await analyzer.exportProfile(name: name, author: author, licence: licence)
        } content: {
            Text("The file holds the identity of the executable, its function hints, and your notes on functions. It holds no game code. Nothing is sent anywhere.").foregroundStyle(.secondary)
            TextField("Name", text: $name, prompt: Text("Game, region and version"))
            TextField("Author", text: $author, prompt: Text("How you want to be named"))
            TextField("Licence", text: $licence, prompt: Text("Such as CC0-1.0"))
        }
    }
}
