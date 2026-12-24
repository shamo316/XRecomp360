import RecompStudioCore
import SwiftUI

struct AnalyzerView: View {
    private enum Pane: String, CaseIterable, Identifiable {
        case overview, functions, imports, hints, releases
        var id: String { rawValue }
        var title: String {
            switch self {
            case .overview: "Overview"
            case .functions: "Functions"
            case .imports: "Imports"
            case .hints: "Hints"
            case .releases: "Releases"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @State private var pane = Pane.overview

    private var analyzer: AnalyzerModel { model.analyzer }

    var body: some View {
        if analyzer.project == nil {
            NoProjectView(symbol: "doc.text.magnifyingglass")
        } else {
            VStack(spacing: 0) {
                bar
                Divider()
                if let problem = analyzer.problem { WarningPanel(error: problem).padding(12) }
                if let snapshot = analyzer.snapshot, let module = analyzer.module {
                    Group {
                        switch pane {
                        case .overview: OverviewPane(snapshot: snapshot, module: module)
                        case .functions: FunctionsPane(module: module)
                        case .imports: ImportsPane(snapshot: snapshot, module: module)
                        case .hints: HintsPane(module: module)
                        case .releases: ReleasesPane(snapshot: snapshot)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Spacer()
                    if analyzer.isBusy { ProgressView("Reading the analysis") }
                    Spacer()
                }
            }
            // Finds changes that were made in an editor.
            .task { analyzer.reload() }
        }
    }

    private var bar: some View {
        @Bindable var bound = model.analyzer
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Picker("Show", selection: $pane) { ForEach(Pane.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("analyzer.pane")
                Spacer()
                if let snapshot = analyzer.snapshot, snapshot.modules.count > 1 {
                    Picker(snapshot.facts.releases.count > 1 ? "Release" : "Module", selection: $bound.selectedModule) {
                        ForEach(snapshot.modules) { Text(snapshot.title(of: $0)).tag(Int64?.some($0.id)) }
                    }
                    .fixedSize()
                }
            }
            HStack(spacing: 12) {
                Button("Analyze") { analyzer.analyze() }
                    .accessibilityIdentifier("analyzer.analyze")
                    .disabled(!canAnalyze)
                    .help("Reads the headers of the executables with ReXGlue's own loader. The game files are not changed.")
                Menu("Export Report") {
                    ForEach(ReportKind.allCases) { kind in
                        ForEach(ReportFormat.allCases) { format in Button("\(kind.title), \(format.title)…") { analyzer.export(kind, as: format) } }
                    }
                }
                .fixedSize()
                .disabled(analyzer.snapshot?.modules.contains { $0.info != nil } != true)
                .accessibilityIdentifier("analyzer.export")
                if let activity = analyzer.activity {
                    ProgressView().controlSize(.small)
                    Text(activity).lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary)
                    Button("Cancel") { analyzer.cancel() }
                } else if model.recompiler.isBusy {
                    Text("A tool is running on this project.").foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
    }

    private var canAnalyze: Bool { !analyzer.isBusy && !model.recompiler.isBusy && model.recompiler.sdk != nil && model.recompiler.hasGame }
}

/// Shown by pages that need an active project.
struct NoProjectView: View {
    let symbol: String
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("No Active Project", systemImage: symbol)
        } description: {
            Text("Create a project, or make one active in Projects.")
        } actions: {
            Button("New Project…") { model.newProject() }.buttonStyle(.borderedProminent)
            Button("Show Projects") { model.section = .projects }
        }
    }
}

/// Says what to do first when an executable has not been read.
struct NotReadView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("Not Read Yet", systemImage: "doc.text.magnifyingglass")
        } description: {
            Text(!model.recompiler.hasGame ? "Choose the game and its executable first." : model.recompiler.sdk == nil ? "ReXGlue reads the executable, and it is not set up yet." : "XRecomp360 has not read this executable yet.")
        } actions: {
            if !model.recompiler.hasGame {
                Button("Choose Game…") { model.chooseGameSource() }
            } else if model.recompiler.sdk == nil {
                Button("Open Recompiler") { model.section = .recompiler }
            } else {
                Button("Analyze") { model.analyzer.analyze() }.disabled(model.analyzer.isBusy || model.recompiler.isBusy)
            }
        }
    }
}

// MARK: Overview

private struct OverviewPane: View {
    let snapshot: AnalysisSnapshot
    let module: GameModule

    var body: some View {
        if let info = module.info {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(info.warnings, id: \.self) { WarningPanel(message: $0) }
                    GroupBox("Executable") {
                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                            row("File", info.path)
                            row("Kind", info.isDLL ? "DLL module" : info.isTitle ? "Program" : "Other")
                            row("Size", "\(info.byteCount.formatted()) bytes")
                            row("Title ID", info.titleID ?? "None in the header", mono: true)
                            row("Media ID", info.mediaID ?? "None in the header", mono: true)
                            row("Version", info.version.map { version in version + (info.baseVersion.map { ", base \($0)" } ?? "") } ?? "None in the header")
                            if let name = info.originalName { row("Original name", name) }
                            row("Load address", "\(info.loadAddress.hexAddress), \(info.imageSize.formatted()) bytes in memory", mono: true)
                            row("Entry point", info.entryPoint.hexAddress, mono: true)
                            row("SHA-256", info.sha256, mono: true)
                            row("Section digest", info.sectionDigest ?? "None in the header", mono: true)
                            if let date = module.analyzedAt { row("Read", "\(date.formatted(date: .abbreviated, time: .shortened)), with the loader of ReXGlue \(info.sdkVersion)") }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    functions
                    GroupBox("Sections") {
                        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                            GridRow { ForEach(["Name", "Address", "Size", "Contents"], id: \.self) { Text($0).foregroundStyle(.secondary) } }
                            ForEach(Array(info.sections.enumerated()), id: \.offset) { _, section in
                                GridRow {
                                    Text(section.name).monospaced()
                                    Text(section.address.hexAddress).monospaced()
                                    Text(Int64(section.size).formatted(.byteCount(style: .memory))).gridColumnAlignment(.trailing)
                                    Text(section.executable ? "Code" : section.writable ? "Data that can change" : "Read only data")
                                }
                            }
                        }
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(20)
                .frame(maxWidth: 1_000, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        } else {
            NotReadView()
        }
    }

    private var functions: some View {
        GroupBox("Functions") {
            VStack(alignment: .leading, spacing: 8) {
                if let entries = snapshot.entries[module.id], let summary = module.functions {
                    Text("\(summary.count.formatted()) functions, read \(summary.importedAt.formatted(date: .abbreviated, time: .shortened)). ReXGlue counted \(summary.reported.formatted()) when it wrote the code.")
                        .accessibilityIdentifier("analyzer.functionCount")
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                        ForEach(FunctionStatus.allCases.reversed()) { status in
                            GridRow {
                                StatusBadge(text: status.title, tone: status.tone)
                                Text(entries.count { $0.statuses.contains(status) }.formatted()).monospacedDigit().gridColumnAlignment(.trailing)
                                Text(status.meaning).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Text("One function can have several statuses.").foregroundStyle(.secondary)
                } else {
                    Text("No function list yet. It comes from the code that ReXGlue generates.").foregroundStyle(.secondary)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ title: String, _ value: String, mono: Bool = false) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).font(mono ? .body.monospaced() : .body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: Imports

private struct ImportsPane: View {
    private struct Row: Identifiable {
        let id: String
        var library: String
        var ordinal: Int
        var name: String
        var kind: String
        var state: String
        var address: String
    }

    let snapshot: AnalysisSnapshot
    let module: GameModule
    @State private var search = ""
    @State private var order = [KeyPathComparator(\Row.name)]

    var body: some View {
        if let info = module.info {
            VStack(spacing: 0) {
                Table(rows(info).sorted(using: order), sortOrder: $order) {
                    TableColumn("Kind", value: \.kind).width(min: 60, ideal: 70, max: 90)
                    TableColumn("Library", value: \.library).width(min: 80, ideal: 110)
                    TableColumn("Ordinal", value: \.ordinal) { Text("\($0.ordinal)").monospacedDigit() }.width(min: 50, ideal: 60, max: 80)
                    TableColumn("Name", value: \.name).width(min: 160, ideal: 280)
                    TableColumn("In the SDK", value: \.state).width(min: 90, ideal: 120)
                    TableColumn("Address", value: \.address) { Text($0.address).monospaced() }.width(min: 90, ideal: 100)
                }
                Divider()
                HStack {
                    TextField("Search imports and exports", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                    Text("^[\(info.imports.reduce(0) { $0 + $1.functions.count }) import](inflect: true), ^[\(info.exports.count) export](inflect: true). “Has code” means that the SDK has an implementation, not that it was tested.")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .font(.callout)
                .padding(10)
            }
        } else {
            NotReadView()
        }
    }

    private func rows(_ info: ExecutableInfo) -> [Row] {
        var result: [Row] = []
        for library in info.imports {
            for item in library.functions {
                let state = library.isKernel ? ReportWriter.describe(item.name.map(snapshot.facts.state(ofImport:)) ?? .missing) : "Module of the game"
                result.append(Row(id: "i\(library.library)\(item.ordinal)", library: library.library, ordinal: item.ordinal, name: item.name ?? "Unknown", kind: "Import", state: state, address: (item.thunk ?? item.slot)?.hexAddress ?? ""))
            }
        }
        for item in info.exports {
            result.append(Row(id: "e\(item.ordinal)", library: "", ordinal: item.ordinal, name: item.name ?? "No name", kind: "Export", state: "", address: item.address.hexAddress))
        }
        let text = search.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? result : result.filter { $0.name.localizedCaseInsensitiveContains(text) || $0.library.localizedCaseInsensitiveContains(text) || $0.address.localizedCaseInsensitiveContains(text) || "\($0.ordinal)" == text }
    }
}

// MARK: Hints and profiles

private struct HintsPane: View {
    let module: GameModule
    @Environment(AppModel.self) private var model

    var body: some View {
        let analyzer = model.analyzer, busy = analyzer.isBusy || model.recompiler.isBusy
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !analyzer.managesFiles {
                    WarningPanel(message: "XRecomp360 does not edit the manifest of an imported project. Add function hints to the manifest yourself.")
                }
                ForEach(analyzer.suggestions, id: \.name) { profile in
                    WarningPanel(message: "There is a profile for exactly this executable: \(profile.name).") { Button("Review…") { analyzer.propose(profile) }.disabled(busy) }
                }
                GroupBox("Function Hints") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("A hint tells ReXGlue where a function starts, how large it is or what it is called. Hints reach the code with the next Generate.").foregroundStyle(.secondary)
                        ForEach(analyzer.hints) { hint in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(hint.address.hexAddress).monospaced()
                                VStack(alignment: .leading, spacing: 2) {
                                    Text([hint.name, hint.size.map { "\($0) bytes" }].compactMap(\.self).joined(separator: ", ").nonEmpty ?? "Function start")
                                    Text(([hint.reason] + [hint.profile.map { "From the profile “\($0)”" }].compactMap(\.self)).filter { !$0.isEmpty }.joined(separator: ". ")).font(.callout).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Edit…") { analyzer.sheet = .hint(hint) }
                                Button("Remove") { analyzer.remove(hint) }
                            }
                            .textSelection(.enabled)
                            .disabled(busy)
                        }
                        if analyzer.hints.isEmpty { Text("No hints. Most functions are found without any.").foregroundStyle(.secondary) }
                        Button("Add Hint…") { analyzer.sheet = .hint(nil) }.accessibilityIdentifier("analyzer.addHint").disabled(busy || !analyzer.managesFiles)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Game Profiles") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("A profile holds what people learned about one exact executable. It has no game code, and it is only used after you have seen what it adds.").foregroundStyle(.secondary)
                        ForEach(analyzer.profiles, id: \.name) { profile in
                            HStack(alignment: .top) {
                                ProfileText(profile: profile)
                                Spacer()
                                Button("Remove") { analyzer.remove(profile) }.disabled(busy)
                            }
                        }
                        if analyzer.profiles.isEmpty { Text("No profile is applied.").foregroundStyle(.secondary) }
                        HStack {
                            Button("Import Profile…") { analyzer.importProfile() }.disabled(busy || !analyzer.managesFiles || module.info == nil)
                            Button("Export Profile…") { analyzer.sheet = .exportProfile }.disabled(busy || module.info == nil)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(20)
            .frame(maxWidth: 1_000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

struct ProfileText: View {
    let profile: GameProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(profile.name).font(.headline)
            Text("\(profile.functions.count) function hints. Tested with ReXGlue \(profile.testedWithSDK.joined(separator: ", ").nonEmpty ?? "(not stated)").").foregroundStyle(.secondary)
            ForEach(Array(profile.knownProblems.enumerated()), id: \.offset) { _, problem in
                VStack(alignment: .leading, spacing: 2) {
                    Text("Known problem: \(problem.title)")
                    Text(problem.detail).font(.callout).foregroundStyle(.secondary)
                    if let link = problem.link { Text(link).font(.callout).foregroundStyle(.secondary) }
                }
            }
            ForEach(Array(profile.sources.enumerated()), id: \.offset) { _, source in
                Text("Source: \(source.title), \(source.author), \(source.licence)" + (source.link.map { ", \($0)" } ?? "")).font(.callout).foregroundStyle(.secondary)
            }
        }
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: Releases

private struct ReleasesPane: View {
    private enum Removal: Identifiable {
        case release(GameRelease), module(GameModule)
        var id: Int64 { switch self { case .release(let release): release.id; case .module(let module): -module.id } }
    }

    let snapshot: AnalysisSnapshot
    @Environment(AppModel.self) private var model
    @State private var removal: Removal?

    var body: some View {
        let analyzer = model.analyzer, releases = snapshot.facts.releases, hasModules = snapshot.modules.contains(where: \.isDLL)
        let blocked = analyzer.isBusy || model.recompiler.isBusy || !analyzer.managesFiles || model.recompiler.sdk == nil || snapshot.modules.first?.info == nil
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("A project can build several releases of one game, or one release with DLL modules of the game. Addresses, notes, hints and tests always belong to one executable.").foregroundStyle(.secondary)
                if !analyzer.managesFiles { WarningPanel(message: "XRecomp360 does not edit the manifest of an imported project, so releases and modules cannot be added here.") }
                ForEach(releases) { release in
                    GroupBox(releases.count > 1 ? "Release: \(release.name)" : "Game") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(release.source?.url.path ?? "No game is chosen").textSelection(.enabled)
                                Spacer()
                                if !release.isMain { Button("Remove…") { removal = .release(release) }.disabled(blocked) }
                            }
                            ForEach(release.modules) { module in
                                HStack(alignment: .firstTextBaseline) {
                                    Image(systemName: module.isDLL ? "puzzlepiece" : "doc").foregroundStyle(.secondary).accessibilityLabel(module.isDLL ? "DLL module" : "Main executable")
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(module.filePath ?? release.entrypointPath ?? "Not chosen")
                                        Text(describe(module)).font(.callout).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if module.isDLL { Button("Remove…") { removal = .module(module) }.disabled(blocked) }
                                }
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                HStack {
                    Button("Add Release…") { analyzer.sheet = .release }.disabled(blocked || hasModules).accessibilityIdentifier("analyzer.addRelease")
                    Button("Add DLL Module…") { analyzer.sheet = .module }.disabled(blocked || releases.count > 1).accessibilityIdentifier("analyzer.addModule")
                }
                if hasModules || releases.count > 1 { Text("ReXGlue cannot combine several releases with DLL modules in one project.").foregroundStyle(.secondary) }
            }
            .padding(20)
            .frame(maxWidth: 1_000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .confirmationDialog("Remove it from the project?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { removal in
            Button("Remove", role: .destructive) {
                switch removal {
                case .release(let release): analyzer.remove(release)
                case .module(let module): analyzer.remove(module)
                }
            }
        } message: { _ in
            Text("Its function list, notes, hints and test results are deleted from the project. The game files are not touched.")
        }
    }

    private func describe(_ module: GameModule) -> String {
        [module.guestPath.map { "Loaded as \($0)" }, module.info?.titleID.map { "Title ID \($0)" }, module.info?.version.map { "version \($0)" }, module.functions.map { "\($0.count.formatted()) functions" }]
            .compactMap(\.self).joined(separator: ", ").nonEmpty ?? "Not read yet"
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

extension FunctionStatus {
    var tone: StatusBadge.Tone {
        switch self {
        case .failed: .error
        case .needsImplementation: .warning
        case .tested: .good
        case .compiled, .implemented, .generated, .analyzed, .discovered: .neutral
        }
    }
}
