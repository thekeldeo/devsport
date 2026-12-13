import AppKit
import DevBarCore
import SwiftUI

struct SavedProjectEditorView: View {
    @Bindable var store: RuntimeStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let draft = Binding($store.activeSavedProjectDraft) {
            VStack(spacing: 12) {
                Text(draft.wrappedValue.existingProjectID == nil ? "New Saved Project" : "Edit Saved Project")
                    .font(.headline)
                    .padding(.top, 16)

                Form {
                    Section {
                        TextField("Project Name", text: draft.name, prompt: Text("My SaaS"))
                        Button("Add Process", systemImage: "plus") {
                            let nextIndex = draft.wrappedValue.processes.count + 1
                            draft.wrappedValue.processes.append(SavedProjectProcessDraft(name: "proc-\(nextIndex)"))
                        }
                    }

                    ForEach(draft.processes) { $process in
                        Section {
                            TextField("Name", text: $process.name, prompt: Text("web"))
                            TextField("Port", text: $process.portText, prompt: Text("Optional"))
                                .monospacedDigit()
                            TextField("Command", text: $process.command, prompt: Text("pnpm dev"))
                                .font(.body.monospaced())
                            HStack {
                                TextField("Working Directory", text: $process.workingDirectory, prompt: Text("~/code/web"))
                                    .font(.body.monospaced())
                                Button("Browse…") {
                                    chooseDirectory { process.workingDirectory = $0 }
                                }
                            }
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
                                .help("Remove process")
                            }
                        }
                    }
                }
                .formStyle(.grouped)

                if let error = draft.wrappedValue.validationError {
                    RuntimeNotice(color: .red, systemImage: "exclamationmark.octagon.fill", message: error)
                }

                HStack {
                    Spacer()
                    Button("Cancel", action: closeEditor)
                        .keyboardShortcut(.cancelAction)
                    Button("Save", action: saveProject)
                        .keyboardShortcut(.defaultAction)
                }
                .padding([.horizontal, .bottom], 16)
            }
            .frame(width: 480, height: 500)
        }
    }

    private func saveProject() {
        guard let draft = store.activeSavedProjectDraft else { return }
        let trimmedName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            store.activeSavedProjectDraft?.validationError = "Please enter a project name."
            return
        }

        for procDraft in draft.processes {
            let portStr = procDraft.portText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !portStr.isEmpty && UInt16(portStr) == nil {
                store.activeSavedProjectDraft?.validationError = "Invalid port '\(portStr)'. Use 1–65535 or leave blank."
                return
            }
        }

        let builtProcesses = draft.processes.compactMap { $0.toSavedProjectProcess() }
        guard !builtProcesses.isEmpty else {
            store.activeSavedProjectDraft?.validationError = "Add at least one process with a command and working directory."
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
