import AppKit
import DevBarCore
import SwiftUI

struct SavedProjectEditorView: View {
    @Bindable var store: RuntimeStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: M3Spacing.md) {
            let isEditing = store.activeSavedProjectDraft?.existingProjectID != nil
            HStack {
                HStack(spacing: M3Spacing.sm) {
                    ZStack {
                        RoundedRectangle(cornerRadius: M3Shape.small)
                            .fill(M3Color.primaryContainer)
                            .frame(width: 28, height: 28)
                        Image(systemName: "square.stack.3d.up.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(M3Color.onPrimaryContainer)
                    }

                    Text(isEditing ? "Edit Saved Project" : "New Saved Project")
                        .font(M3Typography.titleLarge)
                        .foregroundStyle(M3Color.onSurface)
                }

                Spacer()

                Button {
                    store.activeSavedProjectDraft = nil
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .m3Button(.icon, density: .small)
                .help("Close")
            }

            if store.activeSavedProjectDraft != nil {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Project Name")
                        .font(M3Typography.labelMedium)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                    M3TextField(placeholder: "e.g. My SaaS", text: projectNameBinding)
                }

                HStack {
                    Text("Processes")
                        .font(M3Typography.labelMedium)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                    Spacer()
                    Button {
                        let nextIndex = (store.activeSavedProjectDraft?.processes.count ?? 0) + 1
                        store.activeSavedProjectDraft?.processes.append(
                            SavedProjectProcessDraft(name: "proc-\(nextIndex)")
                        )
                    } label: {
                        Label("Add Process", systemImage: "plus")
                    }
                    .m3Button(.tonal, density: .mini)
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
                    M3Banner(
                        tone: .error,
                        systemImage: "exclamationmark.octagon.fill",
                        message: validationError
                    )
                }

                M3Divider()

                HStack {
                    Spacer()
                    Button("Cancel") {
                        store.activeSavedProjectDraft = nil
                        dismiss()
                    }
                    .m3Button(.text, density: .regular)
                    .keyboardShortcut(.cancelAction)

                    Button("Save") {
                        saveProject()
                    }
                    .m3Button(.filled, density: .regular)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(M3Spacing.lg)
        .frame(width: 440)
        .background(M3Color.surface)
        .foregroundStyle(M3Color.onSurface)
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

        return VStack(alignment: .leading, spacing: M3Spacing.sm) {
            HStack(spacing: M3Spacing.xs) {
                M3TextField(placeholder: "Name (e.g. web)", text: nameBinding)

                M3TextField(placeholder: "Port (opt)", text: portBinding, isMonospaced: true)
                    .frame(width: 88)

                Button {
                    guard store.activeSavedProjectDraft?.processes.indices.contains(index) == true else { return }
                    store.activeSavedProjectDraft?.processes.remove(at: index)
                } label: {
                    Image(systemName: "trash")
                }
                .m3Button(.icon, density: .mini)
                .disabled(totalCount <= 1)
                .help("Remove process")
            }

            M3TextField(placeholder: "Command (e.g. pnpm dev)", text: commandBinding, isMonospaced: true)

            HStack(spacing: M3Spacing.xs) {
                M3TextField(placeholder: "Working directory (e.g. ~/code/web)", text: dirBinding, isMonospaced: true)

                Button("Browse...") {
                    chooseDirectory { path in
                        guard store.activeSavedProjectDraft?.processes.indices.contains(index) == true else { return }
                        store.activeSavedProjectDraft?.processes[index].workingDirectory = path
                    }
                }
                .m3Button(.tonal, density: .mini)
            }
        }
        .m3Card(elevation: .low, padding: 10)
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
