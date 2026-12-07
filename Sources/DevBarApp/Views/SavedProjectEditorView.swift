import AppKit
import DevBarCore
import SwiftUI

struct SavedProjectEditorView: View {
    @Bindable var store: RuntimeStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let isEditing = store.activeSavedProjectDraft?.existingProjectID != nil
            HStack {
                Text(isEditing ? "Edit Saved Project" : "New Saved Project")
                    .font(.headline)
                Spacer()
                Button {
                    store.activeSavedProjectDraft = nil
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
            }

            if store.activeSavedProjectDraft != nil {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Project Name")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("e.g. My SaaS", text: projectNameBinding)
                        .textFieldStyle(.roundedBorder)
                }

                HStack {
                    Text("Processes")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        let nextIndex = (store.activeSavedProjectDraft?.processes.count ?? 0) + 1
                        store.activeSavedProjectDraft?.processes.append(
                            SavedProjectProcessDraft(name: "proc-\(nextIndex)")
                        )
                    } label: {
                        Label("Add Process", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        let count = store.activeSavedProjectDraft?.processes.count ?? 0
                        ForEach(0..<count, id: \.self) { index in
                            processDraftCard(at: index, totalCount: count)
                        }
                    }
                }
                .frame(maxHeight: 280)

                if let validationError = store.activeSavedProjectDraft?.validationError {
                    Text(validationError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack {
                    Spacer()
                    Button("Cancel") {
                        store.activeSavedProjectDraft = nil
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)

                    Button("Save") {
                        saveProject()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(16)
        .frame(width: 420)
    }

    private var projectNameBinding: Binding<String> {
        Binding(
            get: { store.activeSavedProjectDraft?.name ?? "" },
            set: { store.activeSavedProjectDraft?.name = $0 }
        )
    }

    private func processDraftCard(at index: Int, totalCount: Int) -> some View {
        let nameBinding = Binding<String>(
            get: {
                guard let list = store.activeSavedProjectDraft?.processes, list.indices.contains(index) else { return "" }
                return list[index].name
            },
            set: {
                guard store.activeSavedProjectDraft?.processes.indices.contains(index) == true else { return }
                store.activeSavedProjectDraft?.processes[index].name = $0
            }
        )
        let portBinding = Binding<String>(
            get: {
                guard let list = store.activeSavedProjectDraft?.processes, list.indices.contains(index) else { return "" }
                return list[index].portText
            },
            set: {
                guard store.activeSavedProjectDraft?.processes.indices.contains(index) == true else { return }
                store.activeSavedProjectDraft?.processes[index].portText = $0
            }
        )
        let commandBinding = Binding<String>(
            get: {
                guard let list = store.activeSavedProjectDraft?.processes, list.indices.contains(index) else { return "" }
                return list[index].command
            },
            set: {
                guard store.activeSavedProjectDraft?.processes.indices.contains(index) == true else { return }
                store.activeSavedProjectDraft?.processes[index].command = $0
            }
        )
        let dirBinding = Binding<String>(
            get: {
                guard let list = store.activeSavedProjectDraft?.processes, list.indices.contains(index) else { return "" }
                return list[index].workingDirectory
            },
            set: {
                guard store.activeSavedProjectDraft?.processes.indices.contains(index) == true else { return }
                store.activeSavedProjectDraft?.processes[index].workingDirectory = $0
            }
        )

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("Name (e.g. web)", text: nameBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)

                TextField("Port (opt)", text: portBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 82)

                Button(role: .destructive) {
                    guard store.activeSavedProjectDraft?.processes.indices.contains(index) == true else { return }
                    store.activeSavedProjectDraft?.processes.remove(at: index)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .disabled(totalCount <= 1)
                .help("Remove process")
            }

            TextField("Command (e.g. pnpm dev)", text: commandBinding)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))

            HStack(spacing: 6) {
                TextField("Working directory (e.g. ~/code/web)", text: dirBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))

                Button("Browse...") {
                    chooseDirectory { path in
                        guard store.activeSavedProjectDraft?.processes.indices.contains(index) == true else { return }
                        store.activeSavedProjectDraft?.processes[index].workingDirectory = path
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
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
