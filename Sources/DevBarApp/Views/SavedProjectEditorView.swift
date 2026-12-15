import AppKit
import DevBarCore
import SwiftUI

@MainActor
private final class SavedProjectEditorState: ObservableObject {
    @Published var draft: SavedProjectEditorDraft

    init(draft: SavedProjectEditorDraft) {
        self.draft = draft
    }
}

struct SavedProjectEditorView: View {
    let store: RuntimeStore
    let initialDraft: SavedProjectEditorDraft
    @StateObject private var editorState: SavedProjectEditorState
    @Environment(\.dismiss) private var dismiss

    init(store: RuntimeStore, initialDraft: SavedProjectEditorDraft) {
        self.store = store
        self.initialDraft = initialDraft
        self._editorState = StateObject(wrappedValue: SavedProjectEditorState(draft: initialDraft))
    }

    var body: some View {
        let singleTargetIndex = singleProcessTargetIndex(in: editorState.draft)
        let isSingleMode = singleTargetIndex != nil

        VStack(spacing: 12) {
            Text(headerTitle(for: editorState.draft, isSingleMode: isSingleMode))
                .font(.headline)
                .padding(.top, 16)

            if let targetIndex = singleTargetIndex {
                singleProcessForm(draft: $editorState.draft, process: $editorState.draft.processes[targetIndex])
            } else {
                fullProjectForm(draft: $editorState.draft)
            }

            if let error = editorState.draft.validationError {
                RuntimeNotice(color: .red, systemImage: "exclamationmark.octagon.fill", message: error)
            }

            HStack {
                if isSingleMode {
                    Button("Edit Full Project...") {
                        editorState.draft.isSingleProcessMode = false
                        editorState.draft.validationError = nil
                    }
                    .pointingHandOnHover()
                }

                Spacer()

                Button("Cancel", action: closeEditor)
                    .keyboardShortcut(.cancelAction)
                    .pointingHandOnHover()

                Button("Save") {
                    if let targetIndex = singleTargetIndex {
                        saveSingleProcess(targetIndex: targetIndex)
                    } else {
                        saveProject()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .pointingHandOnHover()
            }
            .padding([.horizontal, .bottom], 16)
        }
        .frame(width: 480, height: isSingleMode ? 390 : 540)
        .onChange(of: initialDraft) { _, newDraft in
            editorState.draft = newDraft
        }
    }

    private func singleProcessTargetIndex(in draft: SavedProjectEditorDraft) -> Int? {
        guard draft.isSingleProcessMode,
              let targetID = draft.editingProcessID else {
            return nil
        }
        return draft.processes.firstIndex(where: { $0.id == targetID })
    }

    private func headerTitle(for draft: SavedProjectEditorDraft, isSingleMode: Bool) -> String {
        if isSingleMode {
            return "Edit Process"
        }
        return draft.existingProjectID == nil ? "New Saved Project" : "Edit Saved Project"
    }

    private func singleProcessForm(
        draft: Binding<SavedProjectEditorDraft>,
        process: Binding<SavedProjectProcessDraft>
    ) -> some View {
        Form {
            Section {
                LabeledContent("Project") {
                    Text(draft.wrappedValue.name.isEmpty ? "Untitled Project" : draft.wrappedValue.name)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                processFields(process: process)
            } header: {
                Text(process.wrappedValue.name.isEmpty ? "Process" : process.wrappedValue.name)
            }
        }
        .formStyle(.grouped)
    }

    private func fullProjectForm(draft: Binding<SavedProjectEditorDraft>) -> some View {
        Form {
            Section {
                TextField("Project Name", text: draft.name, prompt: Text("My SaaS"))
                Button("Add Process", systemImage: "plus") {
                    let nextIndex = draft.wrappedValue.processes.count + 1
                    draft.wrappedValue.processes.append(SavedProjectProcessDraft(name: "proc-\(nextIndex)"))
                }
                .pointingHandOnHover()
            }

            ForEach(draft.processes) { $process in
                Section {
                    processFields(process: $process)
                } header: {
                    HStack {
                        Text(process.name.isEmpty ? "Process" : process.name)
                        Spacer()
                        Button("Remove process \(process.name)", systemImage: "trash", role: .destructive) {
                            let id = process.id
                            draft.wrappedValue.processes.removeAll { $0.id == id }
                        }
                        .labelStyle(.iconOnly)
                        .disabled(draft.wrappedValue.processes.count <= 1)
                        .pointingHandOnHover(draft.wrappedValue.processes.count > 1)
                        .help("Remove process")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func processFields(process: Binding<SavedProjectProcessDraft>) -> some View {
        TextField("Name", text: process.name, prompt: Text("web"))
        TextField("Port", text: process.portText, prompt: Text("Optional"))
            .monospacedDigit()
        TextField("Command", text: process.command, prompt: Text("pnpm dev"))
            .font(.body.monospaced())
        HStack {
            TextField("Working Directory", text: process.workingDirectory, prompt: Text("~/code/web"))
                .font(.body.monospaced())
            Button("Browse…") {
                chooseDirectory { process.wrappedValue.workingDirectory = $0 }
            }
            .pointingHandOnHover()
        }
        Toggle("Start by default", isOn: process.startByDefault)
            .pointingHandOnHover()
    }

    private func saveSingleProcess(targetIndex: Int) {
        let draft = editorState.draft
        guard draft.processes.indices.contains(targetIndex) else {
            return
        }
        let procDraft = draft.processes[targetIndex]
        let portStr = procDraft.portText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !portStr.isEmpty && UInt16(portStr) == nil {
            editorState.draft.validationError = "Invalid port '\(portStr)'. Use 1–65535 or leave blank."
            return
        }

        guard let builtProcess = procDraft.toSavedProjectProcess() else {
            editorState.draft.validationError = "Enter a command and working directory."
            return
        }

        if let existingID = draft.existingProjectID,
           var existing = store.savedProjects.first(where: { $0.id == existingID }),
           let existingIndex = existing.processes.firstIndex(where: { $0.id == builtProcess.id }) {
            existing.processes[existingIndex] = builtProcess
            store.updateSavedProject(existing)
        } else {
            let fallbackName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            store.createSavedProject(
                name: fallbackName.isEmpty ? builtProcess.name : fallbackName,
                processes: [builtProcess]
            )
        }

        closeEditor()
    }

    private func saveProject() {
        let draft = editorState.draft
        let trimmedName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            editorState.draft.validationError = "Please enter a project name."
            return
        }

        for procDraft in draft.processes {
            let portStr = procDraft.portText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !portStr.isEmpty && UInt16(portStr) == nil {
                editorState.draft.validationError = "Invalid port '\(portStr)'. Use 1–65535 or leave blank."
                return
            }
        }

        let builtProcesses = draft.processes.compactMap { $0.toSavedProjectProcess() }
        guard !builtProcesses.isEmpty else {
            editorState.draft.validationError = "Add at least one process with a command and working directory."
            return
        }

        if let existingID = draft.existingProjectID,
           var existing = store.savedProjects.first(where: { $0.id == existingID }) {
            existing.name = trimmedName
            existing.processes = builtProcesses
            store.updateSavedProject(existing)
        } else {
            store.createSavedProject(name: trimmedName, processes: builtProcesses)
        }

        closeEditor()
    }

    private func closeEditor() {
        store.activeSavedProjectDraft = nil
        dismiss()
    }

    private func chooseDirectory(onSelect: (String) -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Choose Process Working Directory"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            onSelect(url.path)
        }
    }
}
