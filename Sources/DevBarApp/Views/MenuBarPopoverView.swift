import AppKit
import DevBarCore
import SwiftUI

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct MenuBarPopoverView: View {
    @Bindable var store: RuntimeStore
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar

            if let errorMessage = store.lastErrorMessage {
                errorBanner(errorMessage)
            }

            if let logID = store.activeLogProcessID {
                LogDrawerView(store: store, processID: logID) {
                    store.activeLogProcessID = nil
                }
            } else {
                searchField
                runtimeContent
            }

            Divider()
            footerBar
        }
        .padding(12)
        .frame(width: 440)
        .onAppear {
            ensureWindowOpener()
            store.setPopoverOpen(true)
        }
        .onDisappear {
            store.setPopoverOpen(false)
        }
    }

    private func ensureWindowOpener() {
        if store.onOpenConsoleWindow == nil {
            store.onOpenConsoleWindow = { [openWindow] in
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "console")
            }
        }
    }

    // MARK: - Header & Search

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "server.rack")
                .foregroundStyle(.tint)
            Text(DevBarBuildInfo.appName)
                .font(.headline)

            Spacer()

            statusPill("\(store.activeDevPortCount) port\(store.activeDevPortCount == 1 ? "" : "s")", tint: .blue)
            statusPill("\(store.runningStackCount) stack\(store.runningStackCount == 1 ? "" : "s")", tint: .green)

            if !store.isDockerDaemonOnline {
                statusPill("Docker offline", tint: .secondary)
            }

            Button {
                ensureWindowOpener()
                store.openConsoleWindow()
            } label: {
                Label("Console", systemImage: "terminal")
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("Open Process Log Console window")

            Button {
                Task { await store.refreshNow() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("Refresh now")
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .font(.caption)
            TextField("Filter port, folder, path, branch, or process...", text: $store.searchQuery)
                .textFieldStyle(.plain)
                .font(.caption)
            if !store.searchQuery.isEmpty {
                Button {
                    store.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.secondary.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .lineLimit(2)
            Spacer()
            Button {
                store.lastErrorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)
        }
        .padding(8)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - Main Scrollable Content

    private var runtimeContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                let groups = filteredFolderGroups
                let backgroundPorts = filteredBackgroundPorts
                let tier3 = filteredSystemNoisePorts

                if groups.isEmpty && backgroundPorts.isEmpty {
                    emptyDevState
                }

                // Project Folder Groups (Git worktrees & non-Git project folders)
                ForEach(groups) { group in
                    folderCard(group)
                }

                // Background Services (root / system-daemon / no working directory)
                if !backgroundPorts.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Background Services")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(backgroundPorts) { port in
                            portRow(port, workspacePath: nil)
                        }
                    }
                    .padding(10)
                    .background(Color.secondary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                // Tier 3: Collapsible system/app noise
                if !tier3.isEmpty {
                    systemNoiseSection(tier3)
                }
            }
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: ContentHeightKey.self, value: geo.size.height)
                }
            )
        }
        // MenuBarExtra windows give ScrollView no intrinsic height, so size it explicitly
        .frame(height: min(max(store.popoverContentHeight, 60), 420))
        .onPreferenceChange(ContentHeightKey.self) { newHeight in
            if abs(newHeight - store.popoverContentHeight) > 0.5 {
                store.popoverContentHeight = newHeight
            }
        }
    }

    private var emptyDevState: some View {
        VStack(spacing: 6) {
            Text("No active developer ports or Compose stacks")
                .font(.subheadline.weight(.medium))
            Text(store.preferences.watchedWorkspaceRoots.isEmpty
                 ? "Add your code folder in Settings to discover dormant Compose stacks and Git worktrees."
                 : "Start a local server or Compose stack below to manage it here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    // MARK: - Project Folder Group Card

    private func folderCard(_ group: FolderRuntimeGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: "folder.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(group.folderName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let worktree = group.worktree {
                        HStack(spacing: 3) {
                            Image(systemName: worktree.isDetachedHead ? "number" : "arrow.triangle.branch")
                                .font(.system(size: 9))
                            Text(worktree.branch)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.12))
                        .clipShape(Capsule())
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 4) {
                        Button {
                            store.openInFinder(folderPath: group.folderPath)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "folder")
                                    .font(.system(size: 9))
                                Text("Finder")
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .fixedSize()
                        .help("Open \(group.displayPath) in Finder")

                        Button {
                            store.openInIDE(workspacePath: group.folderPath)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "chevron.left.forwardslash.chevron.right")
                                    .font(.system(size: 9))
                                Text("Editor")
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .fixedSize()
                        .help("Open \(group.displayPath) in preferred Code Editor")

                        Button(">_") {
                            store.openInTerminal(workspacePath: group.folderPath, command: nil)
                        }
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .fixedSize()
                        .help("Open \(group.displayPath) in preferred Terminal")
                    }
                }

                Text(group.displayPath)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            ForEach(group.ports) { port in
                portRow(port, workspacePath: group.folderPath)
            }

            ForEach(group.composeStacks) { stack in
                composeStackRow(stack)
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Port & Compose Rows

    private func portRow(_ port: ListeningPort, workspacePath: String?) -> some View {
        let isBusy = store.busyPortIDs.contains(port.id)

        return HStack(spacing: 8) {
            Circle()
                .fill(port.source == .composeService ? Color.cyan : Color.green)
                .frame(width: 7, height: 7)

            Text(port.displayPort)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .frame(width: 54, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text(port.processName)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                if let subtitle = port.rootCommand ?? port.composeProjectName {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if port.source == .hostProcess {
                Text("\(port.formattedCPU) • \(port.formattedMemory)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)

                Button("Logs") {
                    ensureWindowOpener()
                    store.openConsole(for: port)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Inspect logs for PID \(port.pid) in Process Log Console")

                if port.tier != .systemNoise {
                    Menu {
                        if port.isRestartable {
                            Button("Supervised Restart (In-App)") {
                                Task { await store.restartPort(port) }
                            }
                        }
                        if let dir = workspacePath ?? port.rootWorkingDirectory ?? port.workingDirectory {
                            Button("Relaunch in Terminal") {
                                Task {
                                    await store.killPort(port)
                                    store.openInTerminal(workspacePath: dir, command: port.rootCommand)
                                }
                            }
                            Button("Open Shell in Terminal") {
                                store.openInTerminal(workspacePath: dir, command: nil)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    } primaryAction: {
                        if port.isRestartable {
                            Task { await store.restartPort(port) }
                        } else if let dir = workspacePath ?? port.workingDirectory {
                            store.openInTerminal(workspacePath: dir, command: nil)
                        }
                    }
                    .menuStyle(.button)
                    .controlSize(.mini)
                    .disabled(isBusy || (!port.isRestartable && workspacePath == nil))
                    .help("Restart process (click) or Terminal options (menu)")
                }

                Button(role: .destructive) {
                    Task { await store.killPort(port) }
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isBusy)
                .help("Terminate process group (PID \(port.pid))")
            } else {
                Text("container")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)

                Button("Logs") {
                    ensureWindowOpener()
                    store.openConsole(for: port)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Inspect container logs in Process Log Console")
            }
        }
        .padding(.vertical, 2)
    }

    private func composeStackRow(_ stack: ComposeStack) -> some View {
        let isBusy = store.busyStackIDs.contains(stack.id)
        let manifestLabel = stack.manifestPath
            .map { URL(fileURLWithPath: $0).lastPathComponent } ?? "compose.yaml"

        return HStack(spacing: 8) {
            Image(systemName: "shippingbox")
                .font(.caption)
                .foregroundStyle(stackStatusColor(stack.status))
                .frame(width: 14)

            VStack(alignment: .leading, spacing: 1) {
                Text("\(stack.projectName) (\(manifestLabel))")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Text(stackStatusLabel(stack.status))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !stack.services.isEmpty {
                if stack.services.count == 1, let onlyService = stack.services.first {
                    Button("Logs") {
                        ensureWindowOpener()
                        store.openConsole(for: stack, service: onlyService)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Inspect \(onlyService.serviceName) logs in Process Log Console")
                } else {
                    Menu("Logs") {
                        ForEach(stack.services) { svc in
                            Button("\(svc.serviceName) (\(svc.state))") {
                                ensureWindowOpener()
                                store.openConsole(for: stack, service: svc)
                            }
                        }
                    } primaryAction: {
                        ensureWindowOpener()
                        store.openConsole(for: stack, service: stack.services.first)
                    }
                    .menuStyle(.button)
                    .controlSize(.mini)
                    .help("Inspect container service logs in Process Log Console")
                }
            }

            if isBusy {
                ProgressView()
                    .controlSize(.small)
            } else {
                switch stack.status {
                case .stopped:
                    Button("Start") {
                        Task { await store.performComposeAction(.start, on: stack) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)

                case .running, .partial:
                    Button("Restart") {
                        Task { await store.performComposeAction(.restart, on: stack) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button("Stop") {
                        Task { await store.performComposeAction(.stop, on: stack) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                case .transitioning:
                    ProgressView()
                        .controlSize(.small)

                case .daemonOffline:
                    Text("Daemon offline")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Tier 3 System Noise Section

    private func systemNoiseSection(_ ports: [ListeningPort]) -> some View {
        let isExpanded = store.preferences.showSystemNoisePorts
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                store.updatePreferences { $0.showSystemNoisePorts.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                    Text("\(isExpanded ? "Showing" : "Hidden"): \(ports.count) system/app port\(ports.count == 1 ? "" : "s")")
                        .font(.caption)
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                ForEach(ports) { port in
                    portRow(port, workspacePath: nil)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            Button {
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            } label: {
                Label("Settings...", systemImage: "gearshape")
            }
            .buttonStyle(.borderless)
            .font(.caption)

            Spacer()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - Filtering & Helpers

    private var trimmedQuery: String {
        store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var filteredFolderGroups: [FolderRuntimeGroup] {
        guard !trimmedQuery.isEmpty else { return store.folderGroups }
        return store.folderGroups.compactMap { group in
            let headerMatches = group.folderName.lowercased().contains(trimmedQuery)
                || group.folderPath.lowercased().contains(trimmedQuery)
                || group.displayPath.lowercased().contains(trimmedQuery)
                || (group.repo?.name.lowercased().contains(trimmedQuery) ?? false)
                || (group.worktree?.branch.lowercased().contains(trimmedQuery) ?? false)
            if headerMatches {
                return group
            }
            let matchingPorts = group.ports.filter(portMatchesQuery)
            let matchingStacks = group.composeStacks.filter {
                $0.projectName.lowercased().contains(trimmedQuery)
            }
            if matchingPorts.isEmpty && matchingStacks.isEmpty {
                return nil
            }
            return FolderRuntimeGroup(
                folderName: group.folderName,
                folderPath: group.folderPath,
                displayPath: group.displayPath,
                repo: group.repo,
                worktree: group.worktree,
                ports: matchingPorts,
                composeStacks: matchingStacks
            )
        }
    }

    private var filteredBackgroundPorts: [ListeningPort] {
        guard !trimmedQuery.isEmpty else { return store.backgroundServicePorts }
        return store.backgroundServicePorts.filter(portMatchesQuery)
    }

    private var filteredSystemNoisePorts: [ListeningPort] {
        guard !trimmedQuery.isEmpty else { return store.systemNoisePorts }
        return store.systemNoisePorts.filter(portMatchesQuery)
    }

    private func portMatchesQuery(_ port: ListeningPort) -> Bool {
        String(port.port).contains(trimmedQuery)
            || port.displayPort.contains(trimmedQuery)
            || port.processName.lowercased().contains(trimmedQuery)
            || (port.rootCommand?.lowercased().contains(trimmedQuery) ?? false)
            || (port.composeServiceName?.lowercased().contains(trimmedQuery) ?? false)
    }

    private func statusPill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14))
            .foregroundStyle(tint)
            .clipShape(Capsule())
    }

    private func stackStatusLabel(_ status: ComposeStack.Status) -> String {
        switch status {
        case .running: return "Running"
        case .partial: return "Partially running"
        case .stopped: return "Stopped"
        case .transitioning: return "Updating..."
        case .daemonOffline: return "Runtime offline"
        }
    }

    private func stackStatusColor(_ status: ComposeStack.Status) -> Color {
        switch status {
        case .running: return .green
        case .partial: return .orange
        case .stopped: return .secondary
        case .transitioning: return .blue
        case .daemonOffline: return .secondary
        }
    }
}

struct MenuBarPopoverView_Previews: PreviewProvider {
    static var previews: some View {
        MenuBarPopoverView(store: RuntimeStore())
    }
}
