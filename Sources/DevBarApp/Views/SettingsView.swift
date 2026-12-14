import AppKit
import DevBarCore
import SwiftUI

private enum SettingsTab: String, CaseIterable, Identifiable {
    case workspaces
    case toolsAndStartup
    case restartOverrides
    case ignored

    var id: String { rawValue }

    var title: String {
        switch self {
        case .workspaces: return "Workspaces"
        case .toolsAndStartup: return "Tools & Startup"
        case .restartOverrides: return "Restart Commands"
        case .ignored: return "Ignored"
        }
    }

    var systemImage: String {
        switch self {
        case .workspaces: return "folder.badge.gearshape"
        case .toolsAndStartup: return "wrench.and.screwdriver"
        case .restartOverrides: return "terminal"
        case .ignored: return "eye.slash"
        }
    }
}

struct SettingsView: View {
    @Bindable var store: RuntimeStore
    @SceneStorage("devbar.settings.selectedTab") private var selectedTabRawValue: String = SettingsTab.workspaces.rawValue

    var body: some View {
        TabView(selection: $selectedTabRawValue) {
            ForEach(SettingsTab.allCases) { tab in
                Form {
                    switch tab {
                    case .workspaces: workspacesTab
                    case .toolsAndStartup: toolsAndStartupTab
                    case .restartOverrides: restartOverridesTab
                    case .ignored: ignoredProcessesTab
                    }
                }
                .formStyle(.grouped)
                .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                .tag(tab.rawValue)
            }
        }
        .frame(width: 600, height: 440)
    }

    private var workspacesTab: some View {
        Section("Watched Workspace Folders") {
            Text("Porthole watches these folders for Git repositories, worktrees and Docker Compose stacks.")
                .foregroundStyle(.secondary)
            if store.preferences.watchedWorkspaceRoots.isEmpty {
                Text("No workspace folders configured yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(store.preferences.watchedWorkspaceRoots, id: \.self) { rootPath in
                HStack {
                    Label(rootPath, systemImage: "folder")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(rootPath)
                    Spacer()
                    Button("Remove watched folder \(rootPath)", systemImage: "trash", role: .destructive) {
                        store.updatePreferences { $0.removeWorkspaceRoot(rootPath) }
                    }
                    .labelStyle(.iconOnly)
                    .help("Remove watched folder")
                }
            }
            HStack {
                Button("Add Folder…", action: chooseWorkspaceDirectories)
                Spacer()
                Text("\(store.repositories.count) indexed repositor\(store.repositories.count == 1 ? "y" : "ies")")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var toolsAndStartupTab: some View {
        Section("External Developer Tools") {
            Picker("Preferred IDE", selection: preferredIDEBinding) {
                if store.availableIDEs.isEmpty {
                    Text("None detected in /Applications").tag("")
                }
                ForEach(store.availableIDEs) { ide in
                    Text(ide.name).tag(ide.bundleIdentifier)
                }
            }
            Picker("Preferred Terminal", selection: preferredTerminalBinding) {
                if store.availableTerminals.isEmpty {
                    Text("None detected").tag("")
                }
                ForEach(store.availableTerminals) { term in
                    Text(term.name).tag(term.bundleIdentifier)
                }
            }
            Button("Rescan Applications") { store.refreshInstalledTools() }
        }
        Section("Startup") {
            Toggle("Launch Porthole at login", isOn: launchAtLoginBinding)
        }
        Section("Exports") {
            Toggle("Include Porthole attribution in exports", isOn: includeExportAttributionBinding)
            Text("Adds a subtle Porthole comment to exported mprocs.yaml files and Copy for AI Markdown bundles.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var restartOverridesTab: some View {
        Section("Per-Workspace Restart Command Overrides") {
            Text("Leave blank to replay the root command from the process tree, or enter a command for a specific worktree.")
                .foregroundStyle(.secondary)
            let entries = allKnownWorktreePaths
            if entries.isEmpty {
                Text("Add a watched workspace folder or start a dev server to configure workspace overrides.")
                    .foregroundStyle(.secondary)
            }
            ForEach(entries, id: \.path) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(item.label).fontWeight(.medium)
                        Text(item.path)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(item.path)
                        Spacer()
                        if store.preferences.restartCommand(forWorkspace: item.path) != nil {
                            Button("Clear") {
                                store.updatePreferences { $0.setRestartCommand(nil, forWorkspace: item.path) }
                            }
                        }
                    }
                    TextField("Restart command for \(item.label)", text: restartCommandBinding(for: item.path),
                              prompt: Text("Auto-detect root command (e.g. pnpm run dev)"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                }
            }
        }
    }

    private var ignoredProcessesTab: some View {
        Section("Ignored Processes & Containers") {
            Text("Rules hide matching processes or Docker containers from the sidebar without terminating them.")
                .foregroundStyle(.secondary)
            if store.ignoredProcessRules.isEmpty {
                Text("No ignored processes or containers.").foregroundStyle(.secondary)
            }
            ForEach(store.ignoredProcessRules) { rule in
                HStack {
                    Image(systemName: rule.isContainer ? "shippingbox" : "terminal")
                    VStack(alignment: .leading) {
                        Text(rule.displayTitle)
                        if let subtitle = rule.displaySubtitle {
                            Text(subtitle)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(subtitle)
                        }
                    }
                    Spacer()
                    Button("Un-ignore") { store.unignoreRule(id: rule.id) }
                }
            }
            HStack {
                Text("\(store.ignoredProcessRules.count) rule\(store.ignoredProcessRules.count == 1 ? "" : "s")")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear All", role: .destructive) { store.clearAllIgnoredRules() }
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

    private var includeExportAttributionBinding: Binding<Bool> {
        Binding(
            get: { store.preferences.includeExportAttribution },
            set: { enabled in
                store.updatePreferences { $0.includeExportAttribution = enabled }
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
