import RecompStudioCore
import SwiftUI

struct ProjectEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Bindable var editor: ProjectEditorModel

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if editor.mode == .create {
                    originalFiles
                    names
                } else {
                    names
                    if !editor.issues.isEmpty { importIssues }
                    originalFiles
                }
                writtenFolders
            }
            .formStyle(.grouped)
            .disabled(editor.isSaving)

            Divider()
            // Outside the form, so that it is visible wherever the form is scrolled.
            if let error = editor.error {
                WarningPanel(error: error)
                    .accessibilityIdentifier("editor.error")
                    .padding([.horizontal, .top], 16)
            }
            HStack {
                if editor.isSaving {
                    if let progress = editor.progress, progress.totalBytes > 0 {
                        ProgressView(value: Double(progress.bytesRead), total: Double(progress.totalBytes)).frame(width: 140)
                        Text("Calculating checksum").foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    if editor.isSaving { editor.cancelSave() } else { dismiss() }
                }
                .keyboardShortcut(.cancelAction)
                Button(editor.saveTitle) { editor.save(finished: model.editorFinished) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!editor.canSave)
                    .accessibilityIdentifier("editor.save")
            }
            .padding(16)
        }
        .frame(width: 640, height: 540)
        .interactiveDismissDisabled(editor.isSaving)
    }

    private var names: some View {
        Section(editor.mode == .create ? "Name" : editor.title) {
            TextField("Name", text: $editor.displayName, prompt: Text("Title of the game"))
                .accessibilityIdentifier("editor.name")
            if let title = editor.otherTitle {
                HStack {
                    Text("Title in the game: \(title)").font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    Spacer()
                    Button("Use This Title") { editor.displayName = title }.controlSize(.small).accessibilityIdentifier("editor.useTitle")
                }
            }
            TextField("ReXGlue name", text: $editor.rexName, prompt: Text("mygame"))
                .accessibilityIdentifier("editor.rexName")
            if let problem = editor.rexNameProblem {
                Text(problem).font(.callout).foregroundStyle(.red)
            }
            TextField("Description", text: $editor.details, axis: .vertical)
                .lineLimit(2...5)
                .accessibilityIdentifier("editor.details")
        }
    }

    private var importIssues: some View {
        Section("From \(editor.manifest?.lastPathComponent ?? "the manifest")") {
            ForEach(editor.issues, id: \.self) { issue in
                WarningPanel(message: issue)
            }
        }
    }

    /// A new project always has a game.
    private var clearGame: (@MainActor () -> Void)? {
        if editor.mode == .create { return nil }
        return { editor.clearGameSource() }
    }

    private var originalFiles: some View {
        Section {
            PathField(title: "Game", url: editor.draft.gameSource?.url, placeholder: "Folder, package or disc image",
                      clear: clearGame, choose: { editor.chooseGameSource() })
            if let source = editor.draft.gameSource {
                LabeledContent("Kind", value: source.kind.label)
            }
            if let source = editor.draft.gameSource, source.kind != .folder {
                TextField("Executable inside", text: $editor.pathInImage, prompt: Text("default.xex"))
                Text("ReXGlue reads this path inside the source when you generate code.").font(.callout).foregroundStyle(.secondary)
            } else {
                PathField(title: "Executable", url: editor.draft.gameSource?.file(at: editor.draft.entrypointPath),
                          clear: { editor.clearExecutable() }, choose: { editor.chooseExecutable() })
            }
        } header: {
            Text(editor.mode == .create ? "New Project" : "Original game files")
        } footer: {
            Text(editor.mode == .create ? "XRecomp360 only reads these files." : "Optional for now. XRecomp360 only reads these files.").foregroundStyle(.secondary)
        }
    }

    private var writtenFolders: some View {
        Section("Where XRecomp360 writes") {
            if let folder = editor.draft.rexProjectFolder {
                PathField(title: "Imported project", url: folder)
            }
            if editor.mode == .edit {
                PathField(title: "Project folder", url: editor.draft.folder)
            } else {
                PathField(title: "Project folder", url: editor.draft.folder, choose: { editor.chooseFolder() })
            }
            if editor.draft.outputFolder == nil {
                PathField(title: "Output folder", url: editor.outputFolder, choose: { editor.chooseOutputFolder() })
            } else {
                PathField(title: "Output folder", url: editor.outputFolder, clearLabel: "Use the default folder",
                          clear: { editor.useDefaultOutputFolder() }, choose: { editor.chooseOutputFolder() })
            }
        }
    }
}
