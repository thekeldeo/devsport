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
        VStack(alignment: .leading, spacing: M3Spacing.sm) {
            headerBar

            if let errorMessage = store.lastErrorMessage {
                M3Banner(
                    tone: .warning,
                    systemImage: "exclamationmark.triangle.fill",
                    message: errorMessage,
                    onDismiss: { store.lastErrorMessage = nil }
                )
            }

            if let logID = store.activeLogProcessID {
                LogDrawerView(store: store, processID: logID) {
                    store.activeLogProcessID = nil
                }
            } else {
                M3SearchField(
                    placeholder: "Filter port, folder, path, branch, or process...",
                    text: $store.searchQuery
                )
                filterBar
                runtimeContent
            }

            M3Divider()
            footerBar
        }
        .padding(M3Spacing.md)
        .frame(width: 448)
        .background(M3Color.surface)
        .foregroundStyle(M3Color.onSurface)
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

    // MARK: - Header & Filters

    private var headerBar: some View {
        HStack(spacing: M3Spacing.sm) {
            ZStack {
                RoundedRectangle(cornerRadius: M3Shape.small)
                    .fill(M3Color.primaryContainer)
                    .frame(width: 28, height: 28)
                Image(systemName: "server.rack")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(M3Color.onPrimaryContainer)
            }

            Text(DevBarBuildInfo.appName)
                .font(M3Typography.titleMedium)
                .foregroundStyle(M3Color.onSurface)

            Spacer()

            M3Badge(
                text: "\(store.activeDevPortCount) port\(store.activeDevPortCount == 1 ? "" : "s")",
                tone: .primary
            )
            M3Badge(
                text: "\(store.runningStackCount) stack\(store.runningStackCount == 1 ? "" : "s")",
                tone: .success
            )

            if !store.isDockerDaemonOnline {
                M3Badge(text: "Docker offline", tone: .neutral)
            }

            Button {
                ensureWindowOpener()
                store.openConsoleWindow()
            } label: {
                Label("Console", systemImage: "terminal")
            }
            .m3Button(.tonal, density: .mini)
            .help("Open Process Log Console window")

            Button {
                Task { await store.refreshNow() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .m3Button(.icon, density: .mini)
            .help("Refresh now")
        }
    }

    private var filterBar: some View {
        HStack(spacing: M3Spacing.xs) {
            M3SegmentedControl(
                options: Array(RuntimeTab.allCases),
                selection: $store.selectedPopoverTab,
                title: \.displayName
            )

            if store.featureFlags.isProcessHistoryEnabled {
                M3FilterChip(
                    title: "Running only",
                    systemImage: "play.circle",
                    isActive: store.showRunningOnly
                ) {
                    store.showRunningOnly.toggle()
                }
                .help("Hide stopped history entries")
            }
        }
    }

    // MARK: - Main Scrollable Content

    private var historyOrPortsSectionTitle: String {
        if store.featureFlags.isProcessHistoryEnabled {
            return "History"
        }
        switch store.selectedPopoverTab {
        case .dev: return "Active Ports"
        case .docker: return "Docker Ports"
        case .other: return "Other App Ports"
        }
    }

    private var runtimeContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: M3Spacing.md) {
                let projection = store.popoverProjection
                let queryActive = !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

                if projection.isEmpty {
                    emptyTabState
                }

                // 1. Saved Projects first (Dev tab only)
                if !projection.savedProjects.isEmpty {
                    VStack(alignment: .leading, spacing: M3Spacing.sm) {
                        M3SectionHeader("Saved Projects", count: projection.savedProjects.count)

                        ForEach(projection.savedProjects) { proj in
                            savedProjectCard(proj, queryActive: queryActive)
                        }
                    }
                }

                // 2. Docker Compose stacks (Docker tab only)
                if !projection.composeStacks.isEmpty {
                    VStack(alignment: .leading, spacing: M3Spacing.xs) {
                        M3SectionHeader("Docker Compose", count: projection.composeStacks.count)

                        VStack(alignment: .leading, spacing: M3Spacing.xs) {
                            ForEach(projection.composeStacks) { stack in
                                composeStackRow(stack)
                            }
                        }
                        .m3Card(elevation: .low, padding: M3Spacing.sm)
                    }
                }

                // 3. Active ports (or unified History when feature flag is enabled)
                if !projection.historyItems.isEmpty {
                    VStack(alignment: .leading, spacing: M3Spacing.xs) {
                        M3SectionHeader(historyOrPortsSectionTitle, count: projection.historyItems.count) {
                            if store.featureFlags.isProcessHistoryEnabled,
                               projection.historyItems.contains(where: { !$0.isRunning }) {
                                Button("Clear Stopped") {
                                    store.clearStoppedHistory()
                                }
                                .m3Button(.text, density: .mini)
                            }
                        }

                        VStack(alignment: .leading, spacing: M3Spacing.xs) {
                            ForEach(projection.historyItems) { row in
                                historyRow(row)
                            }
                        }
                        .m3Card(elevation: .low, padding: M3Spacing.sm)
                    }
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

    private var emptyTabState: some View {
        let queryActive = !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let runningFilterActive = store.featureFlags.isProcessHistoryEnabled && store.showRunningOnly
        let hasFilter = queryActive || runningFilterActive

        let symbol: String
        let title: String
        let subtitle: String

        if hasFilter {
            symbol = "line.3.horizontal.decrease.circle"
            title = "No matching items in \(store.selectedPopoverTab.displayName)"
            subtitle = store.featureFlags.isProcessHistoryEnabled
                ? "Try clearing the search query or turning off Running only."
                : "Try clearing the search query or switching tabs."
        } else {
            switch store.selectedPopoverTab {
            case .dev:
                symbol = "server.rack"
                title = "No saved projects or active dev ports"
                subtitle = "Create a Saved Project or start a local dev server to see it tracked here."
            case .docker:
                symbol = "shippingbox"
                title = "No Docker stacks or container ports"
                subtitle = "Start a Docker Compose stack or container with published ports to see it here."
            case .other:
                symbol = "macwindow"
                title = "No other app ports listening"
                subtitle = "Listening ports from macOS apps and background services appear here."
            }
        }

        return VStack(spacing: M3Spacing.xs) {
            Image(systemName: symbol)
                .font(.system(size: 22))
                .foregroundStyle(M3Color.onSurfaceVariant.opacity(0.7))
                .padding(.bottom, 2)

            Text(title)
                .font(M3Typography.titleSmall)
                .foregroundStyle(M3Color.onSurface)

            Text(subtitle)
                .font(M3Typography.bodySmall)
                .foregroundStyle(M3Color.onSurfaceVariant)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .m3Card(elevation: .low, padding: M3Spacing.lg)
    }

    // MARK: - Saved Project Card

    private func savedProjectCard(_ projection: SavedProjectProjection, queryActive: Bool) -> some View {
        let project = projection.project
        let isBusyProject = store.busySavedProjectIDs.contains(project.id)
        let isExpanded = store.effectiveExpansion(
            for: projection.groupID,
            kind: .project,
            hasMatches: !projection.processes.isEmpty,
            queryActive: queryActive
        )

        return VStack(alignment: .leading, spacing: M3Spacing.sm) {
            HStack(alignment: .center, spacing: M3Spacing.xs) {
                Button {
                    store.toggleGroup(projection.groupID, kind: .project)
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(M3Color.onSurfaceVariant)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded ? "Collapse \(project.name)" : "Expand \(project.name)")

                Image(systemName: "square.stack.3d.up.fill")
                    .font(.caption)
                    .foregroundStyle(M3Color.primary)

                Text(project.name)
                    .font(M3Typography.titleSmall)
                    .foregroundStyle(M3Color.onSurface)
                    .lineLimit(1)
                    .truncationMode(.middle)

                M3Badge(
                    text: "\(projection.runningCount)/\(projection.totalCount)",
                    tone: projection.runningCount > 0 ? .success : .neutral,
                    isMonospaced: true
                )

                Spacer(minLength: 4)

                if isBusyProject {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    if projection.runningCount < projection.totalCount {
                        Button("Start All") {
                            Task { await store.startProject(id: project.id) }
                        }
                        .m3Button(.filled, density: .mini)
                    }
                    if projection.runningCount > 0 {
                        Button("Stop All") {
                            Task { await store.stopProject(id: project.id) }
                        }
                        .m3Button(.outlined, density: .mini)
                    }
                }
            }

            if isExpanded {
                M3Divider()

                VStack(alignment: .leading, spacing: M3Spacing.xs) {
                    ForEach(projection.processes) { state in
                        savedProcessRow(state)
                    }
                }
            }
        }
        .m3Card(elevation: .standard, padding: 10)
    }

    private func savedProcessRow(_ state: SavedProjectProcessRuntimeState) -> some View {
        let proc = state.process
        let isBusy = store.busySavedProcessIDs.contains(proc.id)
        let displayPort = state.livePort?.displayPort ?? proc.port.map { ":\($0)" } ?? "—"
        let abbreviatedDir = FolderRuntimeGroup.abbreviateHomePath(proc.workingDirectory)
        let hasLogs = state.isRunning || state.supervisedProcess != nil

        return HStack(spacing: M3Spacing.sm) {
            M3StatusDot(
                isActive: state.isRunning,
                activeColor: state.isDocker ? M3Color.tertiary : M3Color.success
            )

            Text(displayPort)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(state.isRunning ? M3Color.primary : M3Color.onSurfaceVariant)
                .frame(width: 52, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text(proc.name)
                    .font(M3Typography.labelLarge)
                    .foregroundStyle(M3Color.onSurface)
                    .lineLimit(1)
                Text("\(proc.command) • \(abbreviatedDir)")
                    .font(M3Typography.monoCaption)
                    .foregroundStyle(M3Color.onSurfaceVariant)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            if isBusy {
                ProgressView()
                    .controlSize(.small)
            } else if state.isRunning {
                if let live = state.livePort, live.source == .hostProcess {
                    Text("\(live.formattedCPU) • \(live.formattedMemory)")
                        .font(M3Typography.monoCaption)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                }

                Button("Logs") {
                    ensureWindowOpener()
                    store.openConsole(forSavedProcess: proc)
                }
                .m3Button(.tonal, density: .mini)

                Button {
                    Task { await store.restartSavedProcess(proc) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .m3Button(.icon, density: .mini)
                .help("Restart \(proc.name)")

                Button {
                    Task { await store.stopSavedProcess(proc) }
                } label: {
                    Image(systemName: "stop.fill")
                }
                .m3Button(.destructiveTonal, density: .mini)
                .help("Stop \(proc.name)")
            } else {
                if hasLogs {
                    Button("Logs") {
                        ensureWindowOpener()
                        store.openConsole(forSavedProcess: proc)
                    }
                    .m3Button(.tonal, density: .mini)
                }

                Button("Start") {
                    Task { await store.startSavedProcess(proc) }
                }
                .m3Button(.filled, density: .mini)
                .disabled(proc.command.isEmpty || proc.workingDirectory.isEmpty)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Unified History Row

    private func historyRow(_ row: HistoryRowProjection) -> some View {
        let isBusy = store.busyHistoryIDs.contains(row.id)
        let abbreviatedDir = row.workingDirectory.map { FolderRuntimeGroup.abbreviateHomePath($0) }
        let subtitleParts = [row.command, abbreviatedDir].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }

        return HStack(spacing: M3Spacing.sm) {
            M3StatusDot(
                isActive: row.isRunning,
                activeColor: row.isDocker ? M3Color.tertiary : M3Color.success
            )

            Text(":\(String(row.port))")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(row.isRunning ? M3Color.primary : M3Color.onSurfaceVariant)
                .frame(width: 52, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(row.processName)
                        .font(M3Typography.labelLarge)
                        .foregroundStyle(M3Color.onSurface)
                        .lineLimit(1)
                    if row.isDocker {
                        M3Badge(text: "Docker", tone: .tertiary)
                    }
                }
                if !subtitleParts.isEmpty {
                    Text(subtitleParts.joined(separator: " • "))
                        .font(M3Typography.monoCaption)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer()

            if isBusy {
                ProgressView()
                    .controlSize(.small)
            } else if row.isRunning {
                if let live = row.livePort, live.source == .hostProcess {
                    Text("\(live.formattedCPU) • \(live.formattedMemory)")
                        .font(M3Typography.monoCaption)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                }

                Button("Logs") {
                    ensureWindowOpener()
                    store.openConsole(forHistoryRow: row)
                }
                .m3Button(.tonal, density: .mini)

                if row.livePort?.source != .composeService {
                    Button {
                        Task { await store.restartHistoryRow(row) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .m3Button(.icon, density: .mini)
                    .disabled(row.livePort?.isRestartable == false && (row.command ?? "").isEmpty)
                    .help("Restart process")

                    Button {
                        Task { await store.stopHistoryRow(row) }
                    } label: {
                        Image(systemName: "stop.fill")
                    }
                    .m3Button(.destructiveTonal, density: .mini)
                    .help("Stop process")
                }
            } else {
                Button("Run") {
                    Task { await store.runHistoryRow(row) }
                }
                .m3Button(.filled, density: .mini)
                .disabled(!row.canRelaunch)
            }

            if row.historyItem != nil && !row.isRunning {
                Button {
                    store.removeHistoryItem(id: row.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption2)
                }
                .m3Button(.icon, density: .mini)
                .help("Remove from history")
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Compose Stack Row

    private func composeStackRow(_ stack: ComposeStack) -> some View {
        let isBusy = store.busyStackIDs.contains(stack.id)
        let manifestLabel = stack.manifestPath
            .map { URL(fileURLWithPath: $0).lastPathComponent } ?? "compose.yaml"

        return HStack(spacing: M3Spacing.sm) {
            Image(systemName: "shippingbox.fill")
                .font(.caption)
                .foregroundStyle(stackStatusColor(stack.status))
                .frame(width: 14)

            VStack(alignment: .leading, spacing: 1) {
                Text("\(stack.projectName) (\(manifestLabel))")
                    .font(M3Typography.labelLarge)
                    .foregroundStyle(M3Color.onSurface)
                    .lineLimit(1)
                Text(stackStatusLabel(stack.status))
                    .font(M3Typography.labelSmall)
                    .foregroundStyle(M3Color.onSurfaceVariant)
            }

            Spacer()

            if !stack.services.isEmpty {
                if stack.services.count == 1, let onlyService = stack.services.first {
                    Button("Logs") {
                        ensureWindowOpener()
                        store.openConsole(for: stack, service: onlyService)
                    }
                    .m3Button(.tonal, density: .mini)
                    .help("Inspect \(onlyService.serviceName) logs in Process Log Console")
                } else {
                    Menu {
                        ForEach(stack.services) { svc in
                            Button("\(svc.serviceName) (\(svc.state))") {
                                ensureWindowOpener()
                                store.openConsole(for: stack, service: svc)
                            }
                        }
                    } label: {
                        M3MenuPillLabel(title: "Logs", variant: .tonal, density: .mini)
                    } primaryAction: {
                        ensureWindowOpener()
                        store.openConsole(for: stack, service: stack.services.first)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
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
                    .m3Button(.filled, density: .mini)

                case .running, .partial:
                    Button("Restart") {
                        Task { await store.performComposeAction(.restart, on: stack) }
                    }
                    .m3Button(.outlined, density: .mini)

                    Button("Stop") {
                        Task { await store.performComposeAction(.stop, on: stack) }
                    }
                    .m3Button(.destructiveTonal, density: .mini)

                case .transitioning:
                    ProgressView()
                        .controlSize(.small)

                case .daemonOffline:
                    M3Badge(text: "Daemon offline", tone: .neutral)
                }
            }
        }
        .padding(.vertical, 2)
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
            .m3Button(.text, density: .mini)

            Spacer()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .m3Button(.text, density: .mini)
        }
    }

    // MARK: - Helpers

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
        case .running: return M3Color.success
        case .partial: return M3Color.warning
        case .stopped: return M3Color.onSurfaceVariant
        case .transitioning: return M3Color.primary
        case .daemonOffline: return M3Color.onSurfaceVariant
        }
    }
}

struct MenuBarPopoverView_Previews: PreviewProvider {
    static var previews: some View {
        MenuBarPopoverView(store: RuntimeStore())
    }
}
