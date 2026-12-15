import DevBarCore
import SwiftUI

struct PackageJSONImportSheetItem: Identifiable {
    let id = UUID()
    let preview: PackageJSONImportPreview
}

@MainActor
private final class PackageJSONImportState: ObservableObject {
    @Published var preview: PackageJSONImportPreview
    @Published var selectedManager: PackageManagerKind
    @Published var validationError: String?

    init(initialPreview: PackageJSONImportPreview) {
        self.preview = initialPreview
        self.selectedManager = initialPreview.packageManager
    }
}

struct PackageJSONImportSheet: View {
    let store: RuntimeStore
    @StateObject private var state: PackageJSONImportState
    @Environment(\.dismiss) private var dismiss

    init(store: RuntimeStore, initialPreview: PackageJSONImportPreview) {
        self.store = store
        self._state = StateObject(wrappedValue: PackageJSONImportState(initialPreview: initialPreview))
    }

    var body: some View {
        VStack(spacing: 12) {
            Text("Import package.json")
                .font(.headline)
                .padding(.top, 16)

            Form {
                Section {
                    TextField("Project Name", text: $state.preview.projectName, prompt: Text("My App"))
                    LabeledContent("Folder") {
                        Text(FolderRuntimeGroup.abbreviateHomePath(state.preview.workingDirectory))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Picker("Package Manager", selection: $state.selectedManager) {
                        ForEach(PackageManagerKind.allCases, id: \.self) { manager in
                            Text(manager.rawValue).tag(manager)
                        }
                    }
                    .onChange(of: state.selectedManager) { _, newManager in
                        updateCommands(for: newManager)
                    }
                }

                Section {
                    ForEach($state.preview.scripts) { $script in
                        HStack(alignment: .top, spacing: 8) {
                            Toggle("", isOn: $script.isSelected)
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                                .padding(.top, 2)
                                .pointingHandOnHover()

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(script.name)
                                        .font(.body.weight(.medium))
                                    Text(script.command)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Text(script.rawScript)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                script.isSelected.toggle()
                            }

                            TextField("Port", text: $script.portText, prompt: Text("Port"))
                                .frame(width: 64)
                                .textFieldStyle(.roundedBorder)
                                .monospacedDigit()
                        }
                    }
                } header: {
                    HStack {
                        Text("Scripts (\(selectedCount)/\(state.preview.scripts.count) selected)")
                        Spacer()
                        Button("Select All") {
                            for idx in state.preview.scripts.indices {
                                state.preview.scripts[idx].isSelected = true
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .pointingHandOnHover()
                    }
                }
            }
            .formStyle(.grouped)

            if let validationError = state.validationError {
                RuntimeNotice(color: .red, systemImage: "exclamationmark.octagon.fill", message: validationError)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .pointingHandOnHover()

                Button("Import Project") {
                    importSelectedScripts()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selectedCount == 0)
                .pointingHandOnHover(selectedCount > 0)
            }
            .padding([.horizontal, .bottom], 16)
        }
        .frame(width: 520, height: 480)
    }

    private var selectedCount: Int {
        state.preview.scripts.filter(\.isSelected).count
    }

    private func updateCommands(for manager: PackageManagerKind) {
        for idx in state.preview.scripts.indices {
            state.preview.scripts[idx].command = manager.command(forScript: state.preview.scripts[idx].name)
        }
    }

    private func importSelectedScripts() {
        let trimmedName = state.preview.projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            state.validationError = "Please enter a project name."
            return
        }

        for script in state.preview.scripts where script.isSelected {
            let portStr = script.portText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !portStr.isEmpty && UInt16(portStr) == nil {
                state.validationError = "Invalid port '\(portStr)' for '\(script.name)'. Use 1–65535 or leave blank."
                return
            }
        }

        let processes = state.preview.buildProcesses()
        guard !processes.isEmpty else {
            state.validationError = "Select at least one script to import."
            return
        }

        store.createSavedProject(name: trimmedName, processes: processes)
        dismiss()
    }
}
