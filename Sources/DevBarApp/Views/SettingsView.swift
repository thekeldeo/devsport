import AppKit
import DevBarCore
import SwiftUI

struct SettingsView: View {
    @Bindable var store: RuntimeStore

    var body: some View {
        TabView {
            workspacesTab
                .tabItem {
                    Label("Workspaces", systemImage: "folder.badge.gearshape")
                }

            toolsAndStartupTab
                .tabItem {
                    Label("Tools & Startup", systemImage: "wrench.and.screwdriver")
                }

            restartOverridesTab
                .tabItem {
                    Label("Restart Commands", systemImage: "terminal")
                }

            ignoredProcessesTab
                .tabItem {
                    Label("Ignored", systemImage: "eye.slash")
                }
        }
        .padding(16)
        .frame(width: 560, height: 400)
    }

    // MARK: - Workspaces Tab

    private var workspacesTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Watched Workspace Folders")
                .font(.headline)

            Text("DevBar watches these folders with FSEvents to index Git repositories, worktrees, and dormant Docker Compose stacks without background polling.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List {
                if store.preferences.watchedWorkspaceRoots.isEmpty {
                    Text("No workspace folders configured yet.")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                } else {
                    ForEach(store.preferences.watchedWorkspaceRoots, id: \.self) { rootPath in
                        HStack(spacing: 8) {
                            Image(systemName: "folder")
                                .foregroundStyle(.tint)
                            Text(rootPath)
                                .font(.system(.caption, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button(role: .destructive) {
                                store.updatePreferences { $0.removeWorkspaceRoot(rootPath) }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove watched folder")
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))

            HStack {
                Button("Add Folder...") {
                    chooseWorkspaceDirectories()
                }
                .buttonStyle(.borderedProminent)

                Spacer()

                Text("\(store.repositories.count) indexed repositor\(store.repositories.count == 1 ? "y" : "ies")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Tools & Startup Tab

    private var toolsAndStartupTab: some View {
        Form {
            Section("External Developer Tools") {
                Picker("Preferred IDE:", selection: preferredIDEBinding) {
                    if store.availableIDEs.isEmpty {
                        Text("None detected in /Applications").tag("")
                    } else {
                        ForEach(store.availableIDEs) { ide in
                            Text(ide.name).tag(ide.bundleIdentifier)
                        }
                    }
                }

                Picker("Preferred Terminal:", selection: preferredTerminalBinding) {
                    if store.availableTerminals.isEmpty {
                        Text("None detected").tag("")
                    } else {
                        ForEach(store.availableTerminals) { term in
                            Text(term.name).tag(term.bundleIdentifier)
                        }
                    }
                }

                HStack {
                    Spacer()
                    Button("Rescan Applications") {
                        store.refreshInstalledTools()
                    }
                    .controlSize(.small)
                }
            }

            Section("Startup") {
                Toggle("Launch DevBar at login", isOn: launchAtLoginBinding)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Restart Command Overrides Tab

    private var restartOverridesTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Per-Workspace Restart Command Overrides")
                .font(.headline)

            Text("Leave blank to replay the root command automatically resolved from the process tree (e.g. `pnpm run dev`). Set an override to pin a custom command for a specific worktree.")
                .font(.caption)
                .foregroundStyle(.secondary)

            let entries = allKnownWorktreePaths
            List {
                if entries.isEmpty {
                    Text("Add a watched workspace folder or start a dev server to configure workspace overrides.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(entries, id: \.path) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(item.label)
                                    .font(.caption.weight(.semibold))
                                Text(item.path)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                if store.preferences.restartCommand(forWorkspace: item.path) != nil {
                                    Button("Clear") {
                                        store.updatePreferences {
                                            $0.setRestartCommand(nil, forWorkspace: item.path)
                                        }
                                    }
                                    .buttonStyle(.borderless)
                                    .font(.caption2)
                                }
                            }

                            TextField(
                                "Auto-detect root command (e.g. pnpm run dev)",
                                text: restartCommandBinding(for: item.path)
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    // MARK: - Ignored Processes Tab

    private var ignoredProcessesTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ignored Processes & Containers")
                .font(.headline)

            Text("Ignored rules hide matching processes or Docker containers from the Process Console sidebar without terminating them.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List {
                if store.ignoredProcessRules.isEmpty {
                    Text("No ignored processes or containers.")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                } else {
                    ForEach(store.ignoredProcessRules) { rule in
                        HStack(spacing: 8) {
                            Image(systemName: rule.isContainer ? "shippingbox" : "terminal")
                                .foregroundStyle(rule.isContainer ? .cyan : .secondary)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.displayTitle)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                if let subtitle = rule.displaySubtitle {
                                    Text(subtitle)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }

                            Spacer()

                            Button("Un-ignore") {
                                store.unignoreRule(id: rule.id)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))

            HStack {
                Text("\(store.ignoredProcessRules.count) rule\(store.ignoredProcessRules.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Clear All", role: .destructive) {
                    store.clearAllIgnoredRules()
                }
                .buttonStyle(.bordered)
                .disabled(store.ignoredProcessRules.isEmpty)
            }
        }
    }

    // MARK: - Bindings & Helpers

    private var preferredIDEBinding: Binding<String> {
        Binding(
            get: { store.selectedIDE?.bundleIdentifier ?? "" },
            set: { newBundleID in
                store.updatePreferences {
                    $0.preferredIDEBundleID = newBundleID.isEmpty ? nil : newBundleID
                }
            }
        )
    }

    private var preferredTerminalBinding: Binding<String> {
        Binding(
            get: { store.selectedTerminal?.bundleIdentifier ?? "" },
            set: { newBundleID in
                store.updatePreferences {
                    $0.preferredTerminalBundleID = newBundleID.isEmpty ? nil : newBundleID
                }
            }
        )
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { store.preferences.launchAtLogin },
            set: { enabled in
                store.setLaunchAtLogin(enabled)
            }
        )
    }

    private func restartCommandBinding(for workspacePath: String) -> Binding<String> {
        Binding(
            get: { store.preferences.restartCommand(forWorkspace: workspacePath) ?? "" },
            set: { value in
                store.updatePreferences {
                    $0.setRestartCommand(value, forWorkspace: workspacePath)
                }
            }
        )
    }

    private var allKnownWorktreePaths: [(label: String, path: String)] {
        var seen = Set<String>()
        var result: [(label: String, path: String)] = []

        for repo in store.repositories {
            for wt in repo.worktrees {
                if seen.insert(wt.path).inserted {
                    result.append((label: "\(repo.name) (\(wt.branch))", path: wt.path))
                }
            }
        }
        for path in store.preferences.workspaceRestartCommands.keys.sorted() {
            if seen.insert(path).inserted {
                let fallbackLabel = URL(fileURLWithPath: path).lastPathComponent
                result.append((label: fallbackLabel, path: path))
            }
        }
        return result
    }

    private func chooseWorkspaceDirectories() {
        let panel = NSOpenPanel()
        panel.title = "Choose Workspace Root Folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false

        if panel.runModal() == .OK {
            let paths = panel.urls.map(\.path)
            store.updatePreferences { prefs in
                for path in paths {
                    prefs.addWorkspaceRoot(path)
                }
            }
        }
    }
}

struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        SettingsView(store: RuntimeStore())
    }
}
