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

    private var selectedTab: SettingsTab {
        SettingsTab(rawValue: selectedTabRawValue) ?? .workspaces
    }

    var body: some View {
        VStack(alignment: .leading, spacing: M3Spacing.lg) {
            navigationBar

            Group {
                switch selectedTab {
                case .workspaces:
                    workspacesTab
                case .toolsAndStartup:
                    toolsAndStartupTab
                case .restartOverrides:
                    restartOverridesTab
                case .ignored:
                    ignoredProcessesTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(M3Spacing.lg)
        .frame(width: 600, height: 440)
        .background(M3Color.surface)
        .foregroundStyle(M3Color.onSurface)
    }

    private var navigationBar: some View {
        HStack(spacing: 4) {
            ForEach(SettingsTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        selectedTabRawValue = tab.rawValue
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 11, weight: .medium))
                        Text(tab.title)
                            .font(M3Typography.labelMedium)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .foregroundStyle(isSelected ? M3Color.onSecondaryContainer : M3Color.onSurfaceVariant)
                    .background(isSelected ? M3Color.secondaryContainer : Color.clear)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(M3Color.surfaceContainer)
        .overlay(
            Capsule()
                .strokeBorder(M3Color.outlineVariant.opacity(0.5), lineWidth: 1)
        )
        .clipShape(Capsule())
    }

    // MARK: - Workspaces Tab

    private var workspacesTab: some View {
        VStack(alignment: .leading, spacing: M3Spacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Watched Workspace Folders")
                    .font(M3Typography.titleMedium)
                    .foregroundStyle(M3Color.onSurface)

                Text("DevBar watches these folders with FSEvents to index Git repositories, worktrees, and dormant Docker Compose stacks without background polling.")
                    .font(M3Typography.bodySmall)
                    .foregroundStyle(M3Color.onSurfaceVariant)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: M3Spacing.xs) {
                    if store.preferences.watchedWorkspaceRoots.isEmpty {
                        Text("No workspace folders configured yet.")
                            .foregroundStyle(M3Color.onSurfaceVariant)
                            .font(M3Typography.bodyMedium)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(M3Spacing.sm)
                    } else {
                        ForEach(Array(store.preferences.watchedWorkspaceRoots.enumerated()), id: \.element) { index, rootPath in
                            if index > 0 {
                                M3Divider()
                            }
                            HStack(spacing: M3Spacing.sm) {
                                Image(systemName: "folder.fill")
                                    .foregroundStyle(M3Color.primary)
                                Text(rootPath)
                                    .font(M3Typography.monoBody)
                                    .foregroundStyle(M3Color.onSurface)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button {
                                    store.updatePreferences { $0.removeWorkspaceRoot(rootPath) }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .m3Button(.icon, density: .mini)
                                .help("Remove watched folder")
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .m3Card(elevation: .low, padding: M3Spacing.sm)

            HStack {
                Button("Add Folder...") {
                    chooseWorkspaceDirectories()
                }
                .m3Button(.filled, density: .small)

                Spacer()

                M3Badge(
                    text: "\(store.repositories.count) indexed repositor\(store.repositories.count == 1 ? "y" : "ies")",
                    tone: .neutral
                )
            }
        }
    }

    // MARK: - Tools & Startup Tab

    private var toolsAndStartupTab: some View {
        VStack(alignment: .leading, spacing: M3Spacing.md) {
            VStack(alignment: .leading, spacing: M3Spacing.md) {
                Text("External Developer Tools")
                    .font(M3Typography.titleMedium)
                    .foregroundStyle(M3Color.onSurface)

                HStack {
                    Text("Preferred IDE")
                        .font(M3Typography.bodyMedium)
                        .foregroundStyle(M3Color.onSurface)
                    Spacer()
                    Picker("Preferred IDE", selection: preferredIDEBinding) {
                        if store.availableIDEs.isEmpty {
                            Text("None detected in /Applications").tag("")
                        } else {
                            ForEach(store.availableIDEs) { ide in
                                Text(ide.name).tag(ide.bundleIdentifier)
                            }
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }

                M3Divider()

                HStack {
                    Text("Preferred Terminal")
                        .font(M3Typography.bodyMedium)
                        .foregroundStyle(M3Color.onSurface)
                    Spacer()
                    Picker("Preferred Terminal", selection: preferredTerminalBinding) {
                        if store.availableTerminals.isEmpty {
                            Text("None detected").tag("")
                        } else {
                            ForEach(store.availableTerminals) { term in
                                Text(term.name).tag(term.bundleIdentifier)
                            }
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }

                HStack {
                    Spacer()
                    Button("Rescan Applications") {
                        store.refreshInstalledTools()
                    }
                    .m3Button(.outlined, density: .small)
                }
            }
            .m3Card(elevation: .low, padding: M3Spacing.lg)

            VStack(alignment: .leading, spacing: M3Spacing.sm) {
                Text("Startup")
                    .font(M3Typography.titleMedium)
                    .foregroundStyle(M3Color.onSurface)

                Toggle("Launch DevBar at login", isOn: launchAtLoginBinding)
                    .font(M3Typography.bodyMedium)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .m3Card(elevation: .low, padding: M3Spacing.lg)

            Spacer()
        }
    }

    // MARK: - Restart Command Overrides Tab

    private var restartOverridesTab: some View {
        VStack(alignment: .leading, spacing: M3Spacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Per-Workspace Restart Command Overrides")
                    .font(M3Typography.titleMedium)
                    .foregroundStyle(M3Color.onSurface)

                Text("Leave blank to replay the root command automatically resolved from the process tree (e.g. `pnpm run dev`). Set an override to pin a custom command for a specific worktree.")
                    .font(M3Typography.bodySmall)
                    .foregroundStyle(M3Color.onSurfaceVariant)
            }

            let entries = allKnownWorktreePaths
            ScrollView {
                VStack(alignment: .leading, spacing: M3Spacing.sm) {
                    if entries.isEmpty {
                        Text("Add a watched workspace folder or start a dev server to configure workspace overrides.")
                            .font(M3Typography.bodyMedium)
                            .foregroundStyle(M3Color.onSurfaceVariant)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(M3Spacing.sm)
                    } else {
                        ForEach(Array(entries.enumerated()), id: \.element.path) { index, item in
                            if index > 0 {
                                M3Divider()
                            }
                            VStack(alignment: .leading, spacing: M3Spacing.xs) {
                                HStack(spacing: M3Spacing.xs) {
                                    Text(item.label)
                                        .font(M3Typography.labelLarge)
                                        .foregroundStyle(M3Color.onSurface)
                                    Text(item.path)
                                        .font(M3Typography.monoCaption)
                                        .foregroundStyle(M3Color.onSurfaceVariant)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    if store.preferences.restartCommand(forWorkspace: item.path) != nil {
                                        Button("Clear") {
                                            store.updatePreferences {
                                                $0.setRestartCommand(nil, forWorkspace: item.path)
                                            }
                                        }
                                        .m3Button(.text, density: .mini)
                                    }
                                }

                                M3TextField(
                                    placeholder: "Auto-detect root command (e.g. pnpm run dev)",
                                    text: restartCommandBinding(for: item.path),
                                    isMonospaced: true
                                )
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .m3Card(elevation: .low, padding: M3Spacing.sm)
        }
    }

    // MARK: - Ignored Processes Tab

    private var ignoredProcessesTab: some View {
        VStack(alignment: .leading, spacing: M3Spacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Ignored Processes & Containers")
                    .font(M3Typography.titleMedium)
                    .foregroundStyle(M3Color.onSurface)

                Text("Ignored rules hide matching processes or Docker containers from the Process Console sidebar without terminating them.")
                    .font(M3Typography.bodySmall)
                    .foregroundStyle(M3Color.onSurfaceVariant)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: M3Spacing.xs) {
                    if store.ignoredProcessRules.isEmpty {
                        Text("No ignored processes or containers.")
                            .foregroundStyle(M3Color.onSurfaceVariant)
                            .font(M3Typography.bodyMedium)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(M3Spacing.sm)
                    } else {
                        ForEach(Array(store.ignoredProcessRules.enumerated()), id: \.element.id) { index, rule in
                            if index > 0 {
                                M3Divider()
                            }
                            HStack(spacing: M3Spacing.sm) {
                                Image(systemName: rule.isContainer ? "shippingbox.fill" : "terminal")
                                    .foregroundStyle(rule.isContainer ? M3Color.tertiary : M3Color.onSurfaceVariant)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rule.displayTitle)
                                        .font(M3Typography.labelLarge)
                                        .foregroundStyle(M3Color.onSurface)
                                        .lineLimit(1)
                                    if let subtitle = rule.displaySubtitle {
                                        Text(subtitle)
                                            .font(M3Typography.monoCaption)
                                            .foregroundStyle(M3Color.onSurfaceVariant)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }

                                Spacer()

                                Button("Un-ignore") {
                                    store.unignoreRule(id: rule.id)
                                }
                                .m3Button(.outlined, density: .mini)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .m3Card(elevation: .low, padding: M3Spacing.sm)

            HStack {
                M3Badge(
                    text: "\(store.ignoredProcessRules.count) rule\(store.ignoredProcessRules.count == 1 ? "" : "s")",
                    tone: .neutral
                )

                Spacer()

                Button("Clear All") {
                    store.clearAllIgnoredRules()
                }
                .m3Button(.destructiveTonal, density: .small)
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
