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
        VStack(alignment: .leading, spacing: 8) {
            headerBar

            if let errorMessage = store.lastErrorMessage {
                RuntimeNotice(
                    color: .orange,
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
                RuntimeSearchField(
                    placeholder: "Filter port, folder, path, branch, or process...",
                    text: $store.searchQuery
                )
                filterBar
                runtimeContent
            }

            Divider()
            footerBar
        }
        .padding(12)
        .frame(width: 448)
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
        HStack(spacing: 8) {
            DevsportMark(size: 16)
                .accessibilityHidden(true)
                .foregroundStyle(.secondary)

            Text(DevBarBuildInfo.appName)
                .font(.headline)

            Spacer()

            Text("\(store.activeDevPortCount) port\(store.activeDevPortCount == 1 ? "" : "s")")
                .font(.caption)
                .foregroundStyle(.primary)
            Text("\(store.runningStackCount) stack\(store.runningStackCount == 1 ? "" : "s")")
                .font(.caption)
                .foregroundStyle(.secondary)

            if !store.isDockerDaemonOnline {
                Text("Docker offline")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                ensureWindowOpener()
                store.openConsoleWindow()
            } label: {
                Label("Console", systemImage: "terminal")
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .pointingHandOnHover()
            .help("Open Process Log Console window")

            Button {
                Task { await store.refreshNow() }
            } label: {
                AnimatedRefreshIcon(isRefreshing: store.isRefreshing, size: 12)
                    .padding(3)
            }
            .buttonStyle(.borderless)
            .controlSize(.mini)
            .runtimeHoverHighlight(cornerRadius: 4)
            .pointingHandOnHover()
            .accessibilityLabel("Refresh now")
            .help("Refresh now")
        }
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            Picker("Category", selection: $store.selectedPopoverTab) {
                ForEach(RuntimeTab.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .pointingHandOnHover()

            if store.featureFlags.isProcessHistoryEnabled {
                Toggle("Running only", isOn: $store.showRunningOnly)
                    .toggleStyle(.checkbox)
                    .pointingHandOnHover()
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
        case .databases: return "Database Ports"
        case .docker: return "Docker Ports"
        case .other: return "Other App Ports"
        }
    }

    private var runtimeContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                let projection = store.popoverProjection
                let queryActive = !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

                if projection.isEmpty {
                    emptyTabState
                }

                // 1. Saved Projects first (Dev tab only)
                if !projection.savedProjects.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        RuntimeSectionHeader("Saved Projects", count: projection.savedProjects.count)

                        ForEach(projection.savedProjects) { proj in
                            savedProjectSection(proj, queryActive: queryActive)
                        }
                    }
                }

                // 2. Docker Compose stacks (Docker tab only)
                if !projection.composeStacks.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        RuntimeSectionHeader("Docker Compose", count: projection.composeStacks.count)

                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(projection.composeStacks) { stack in
                                composeStackRow(stack)
                            }
                        }
                    }
                }

                // 3. Active ports (or unified History when feature flag is enabled)
                if !projection.historyItems.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        RuntimeSectionHeader(historyOrPortsSectionTitle, count: projection.historyItems.count) {
                            if store.featureFlags.isProcessHistoryEnabled,
                               projection.historyItems.contains(where: { !$0.isRunning }) {
                                Button("Clear Stopped") {
                                    store.clearStoppedHistory()
                                }
                                .buttonStyle(.borderless)
                                .controlSize(.mini)
                                .runtimeHoverHighlight(cornerRadius: 4)
                                .pointingHandOnHover()
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(projection.historyItems) { row in
                                historyRow(row)
                            }
                        }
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
            case .databases:
                symbol = "cylinder.split.1x2"
                title = "No active database ports"
                subtitle = "Local and containerized database servers appear here."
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

        return VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 22))
                .foregroundStyle(Color.secondary.opacity(0.7))
                .padding(.bottom, 2)

            Text(title)
                .font(.headline)

            Text(subtitle)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Saved Project Section

    private func savedProjectSection(_ projection: SavedProjectProjection, queryActive: Bool) -> some View {
        let project = projection.project
        let displayState = store.displayState(forSavedProject: projection)
        let isBusyProject = store.busySavedProjectIDs.contains(project.id)
        let isExpanded = store.effectiveExpansion(
            for: projection.groupID,
            kind: .project,
            hasMatches: !projection.processes.isEmpty,
            queryActive: queryActive
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Button {
                    store.toggleGroup(projection.groupID, kind: .project)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 14, height: 14)

                        Image(systemName: "square.stack.3d.up.fill")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)

                        Text(project.name)
                            .font(.headline)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text("\(projection.runningCount)/\(projection.totalCount)")
                            .font(.caption.monospaced())
                            .foregroundStyle(projection.runningCount > 0 ? Color.green : Color.secondary)

                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()
                .accessibilityLabel(isExpanded ? "Collapse \(project.name)" : "Expand \(project.name)")
                .help(isExpanded ? "Collapse \(project.name)" : "Expand \(project.name)")

                if displayState.isTransitioning || isBusyProject {
                    RuntimeStatus(
                        state: displayState.isTransitioning ? displayState : .updating,
                        showTransitionLabel: true
                    )
                } else {
                    if projection.hasStoppedDefaultProcesses {
                        Button("Start All") {
                            Task { await store.startProject(id: project.id) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        .pointingHandOnHover()
                    }
                    if projection.runningCount > 0 {
                        Button("Stop All") {
                            Task { await store.stopProject(id: project.id) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .pointingHandOnHover()
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
            .runtimeHoverHighlight(cornerRadius: 6)
            .contextMenu {
                savedProjectContextMenu(projection)
            }

            if isExpanded {
                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(projection.processes) { state in
                        savedProcessRow(state, project: project)
                    }
                }
            }
        }
    }

    private func savedProcessRow(_ state: SavedProjectProcessRuntimeState, project: SavedProject) -> some View {
        let projectID = project.id
        let proc = state.process
        let displayName = project.displayLabel(for: proc)
        let displayState = store.displayState(forSavedProcess: state)
        let isBusy = store.busySavedProcessIDs.contains(proc.id)
        let displayPort = state.livePort?.displayPort ?? proc.port.map { ":\($0)" } ?? "—"
        let abbreviatedDir = FolderRuntimeGroup.abbreviateHomePath(proc.workingDirectory)
        let hasLogs = state.isRunning || state.supervisedProcess != nil
        let canStart = !proc.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !proc.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return HStack(spacing: 8) {
            RuntimeStatus(state: displayState)

            ProcessIconView(
                command: proc.command,
                processName: proc.name,
                executablePath: state.liveProcess?.executablePath ?? state.livePort?.executablePath,
                isDocker: state.isDocker,
                size: 16,
                isDimmed: !state.isRunning && !displayState.isTransitioning
            )

            Text(displayPort)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(state.isRunning ? Color.accentColor : Color.secondary)
                .frame(width: 52, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(displayName)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if !proc.startByDefault {
                        Text("Manual")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                Text("\(proc.command) • \(abbreviatedDir)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            if displayState.isTransitioning || isBusy {
                RuntimeStatus(
                    state: displayState.isTransitioning ? displayState : .starting,
                    showTransitionLabel: true
                )
            } else if state.isRunning {
                if let live = state.livePort, live.source == .hostProcess {
                    Text("\(live.formattedCPU) • \(live.formattedMemory)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                Button("Logs") {
                    ensureWindowOpener()
                    store.openConsole(forSavedProcess: proc)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .pointingHandOnHover()

                Button {
                    Task { await store.restartSavedProcess(proc) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
                .pointingHandOnHover()
                .accessibilityLabel("Restart \(proc.name)")
                .help("Restart \(proc.name)")

                Button {
                    Task { await store.stopSavedProcess(proc) }
                } label: {
                    Image(systemName: "stop.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .tint(.red)
                .pointingHandOnHover()
                .accessibilityLabel("Stop \(proc.name)")
                .help("Stop \(proc.name)")
            } else {
                if hasLogs {
                    Button("Logs") {
                        ensureWindowOpener()
                        store.openConsole(forSavedProcess: proc)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .pointingHandOnHover()
                }

                Button("Start") {
                    Task { await store.startSavedProcess(proc) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .disabled(!canStart)
                .pointingHandOnHover(canStart)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .runtimeHoverHighlight(cornerRadius: 6)
        .contextMenu {
            savedProcessContextMenu(state, projectID: projectID, hasLogs: hasLogs, canStart: canStart)
        }
    }

    // MARK: - Unified History Row

    private func historyRow(_ row: HistoryRowProjection) -> some View {
        let displayState = store.displayState(forHistoryRow: row)
        let isBusy = store.busyHistoryIDs.contains(row.id)
        let abbreviatedDir = row.workingDirectory.map { FolderRuntimeGroup.abbreviateHomePath($0) }
        let subtitleParts = [row.command, abbreviatedDir].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        let canRestartLive = !(row.livePort?.isRestartable == false && (row.command ?? "").isEmpty)

        return HStack(spacing: 8) {
            RuntimeStatus(state: displayState)

            ProcessIconView(
                command: row.command,
                processName: row.processName,
                executablePath: row.livePort?.executablePath,
                composeServiceName: row.livePort?.composeServiceName,
                isDocker: row.isDocker,
                size: 16,
                isDimmed: !row.isRunning && !displayState.isTransitioning
            )

            Text(":\(String(row.port))")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(row.isRunning ? Color.accentColor : Color.secondary)
                .frame(width: 52, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(row.processName)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if row.isDocker {
                        Text("Docker")
                            .font(.caption)
                            .foregroundStyle(Color.teal)
                    }
                }
                if !subtitleParts.isEmpty {
                    Text(subtitleParts.joined(separator: " • "))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer()

            if displayState.isTransitioning || isBusy {
                RuntimeStatus(
                    state: displayState.isTransitioning ? displayState : .starting,
                    showTransitionLabel: true
                )
            } else if row.isRunning {
                if let live = row.livePort, live.source == .hostProcess {
                    Text("\(live.formattedCPU) • \(live.formattedMemory)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                Button("Logs") {
                    ensureWindowOpener()
                    store.openConsole(forHistoryRow: row)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .pointingHandOnHover()

                if row.livePort?.source != .composeService {
                    Button {
                        Task { await store.restartHistoryRow(row) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.mini)
                    .disabled(!canRestartLive)
                    .pointingHandOnHover(canRestartLive)
                    .accessibilityLabel("Restart process")
                    .help("Restart process")

                    Button {
                        Task { await store.stopHistoryRow(row) }
                    } label: {
                        Image(systemName: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .tint(.red)
                    .pointingHandOnHover()
                    .accessibilityLabel("Stop process")
                    .help("Stop process")
                }
            } else {
                Button("Run") {
                    Task { await store.runHistoryRow(row) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .disabled(!row.canRelaunch)
                .pointingHandOnHover(row.canRelaunch)
            }

            if row.historyItem != nil && !row.isRunning && !displayState.isTransitioning {
                Button {
                    store.removeHistoryItem(id: row.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
                .pointingHandOnHover()
                .accessibilityLabel("Remove from history")
                .help("Remove from history")
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .runtimeHoverHighlight(cornerRadius: 6)
        .contextMenu {
            historyRowContextMenu(row, canRestartLive: canRestartLive)
        }
    }

    // MARK: - Compose Stack Row

    private func composeStackRow(_ stack: ComposeStack) -> some View {
        let displayState = store.displayState(forComposeStack: stack)
        let isBusy = store.busyStackIDs.contains(stack.id)
        let manifestLabel = stack.manifestPath
            .map { URL(fileURLWithPath: $0).lastPathComponent } ?? "compose.yaml"
        let singleServiceName = stack.services.count == 1 ? stack.services.first?.serviceName : nil

        return HStack(spacing: 8) {
            RuntimeStatus(state: displayState)

            ProcessIconView(
                composeServiceName: singleServiceName,
                isDocker: true,
                size: 16,
                isDimmed: displayState == .stopped
            )

            VStack(alignment: .leading, spacing: 1) {
                Text("\(stack.projectName) (\(manifestLabel))")
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(stackStatusLabel(stack.status))
                    .font(.caption)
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
                    .pointingHandOnHover()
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
                        Text("Logs")
                    } primaryAction: {
                        ensureWindowOpener()
                        store.openConsole(for: stack, service: stack.services.first)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .pointingHandOnHover()
                    .help("Inspect container service logs in Process Log Console")
                }
            }

            if displayState == .updating || isBusy || stack.status == .transitioning {
                RuntimeStatus(state: .updating, showTransitionLabel: true)
            } else {
                switch stack.status {
                case .stopped:
                    Button("Start") {
                        Task { await store.performComposeAction(.start, on: stack) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .pointingHandOnHover()

                case .running, .partial:
                    Button("Restart") {
                        Task { await store.performComposeAction(.restart, on: stack) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .pointingHandOnHover()

                    Button("Stop") {
                        Task { await store.performComposeAction(.stop, on: stack) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .tint(.red)
                    .pointingHandOnHover()

                case .transitioning:
                    RuntimeStatus(state: .updating, showTransitionLabel: true)

                case .daemonOffline:
                    Text("Daemon offline")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .runtimeHoverHighlight(cornerRadius: 6)
        .contextMenu {
            composeStackContextMenu(stack)
        }
    }

    // MARK: - Context Menus

    @ViewBuilder
    private func savedProjectContextMenu(_ projection: SavedProjectProjection) -> some View {
        let project = projection.project
        if projection.hasStoppedDefaultProcesses {
            Button("Start All") {
                Task { await store.startProject(id: project.id) }
            }
        }
        if projection.runningCount > 0 {
            Button("Stop All") {
                Task { await store.stopProject(id: project.id) }
            }
        }
        Divider()
        Button("Edit Project...") {
            ensureWindowOpener()
            store.openEditProject(id: project.id, activateConsole: true)
        }
    }

    @ViewBuilder
    private func savedProcessContextMenu(
        _ state: SavedProjectProcessRuntimeState,
        projectID: UUID,
        hasLogs: Bool,
        canStart: Bool
    ) -> some View {
        let proc = state.process
        if state.isRunning {
            Button("Restart") {
                Task { await store.restartSavedProcess(proc) }
            }
            Button("Stop", role: .destructive) {
                Task { await store.stopSavedProcess(proc) }
            }
        } else {
            Button("Start") {
                Task { await store.startSavedProcess(proc) }
            }
            .disabled(!canStart)
        }

        if hasLogs {
            Button("Logs") {
                ensureWindowOpener()
                store.openConsole(forSavedProcess: proc)
            }
        }

        Divider()

        Button("Edit Process...") {
            ensureWindowOpener()
            store.openEditSavedProcess(projectID: projectID, processID: proc.id, activateConsole: true)
        }
        Button("Edit Project...") {
            ensureWindowOpener()
            store.openEditProject(id: projectID, activateConsole: true)
        }

        workspaceLauncherMenuItems(for: proc.workingDirectory)
    }

    @ViewBuilder
    private func historyRowContextMenu(_ row: HistoryRowProjection, canRestartLive: Bool) -> some View {
        if row.isRunning {
            Button("Logs") {
                ensureWindowOpener()
                store.openConsole(forHistoryRow: row)
            }
            if row.livePort?.source != .composeService {
                Button("Restart") {
                    Task { await store.restartHistoryRow(row) }
                }
                .disabled(!canRestartLive)
                Button("Stop", role: .destructive) {
                    Task { await store.stopHistoryRow(row) }
                }
            }
        } else if row.canRelaunch {
            Button("Run") {
                Task { await store.runHistoryRow(row) }
            }
        }

        workspaceLauncherMenuItems(for: row.workingDirectory)

        if row.historyItem != nil && !row.isRunning {
            Divider()
            Button("Remove from History", role: .destructive) {
                store.removeHistoryItem(id: row.id)
            }
        }
    }

    @ViewBuilder
    private func composeStackContextMenu(_ stack: ComposeStack) -> some View {
        switch stack.status {
        case .stopped:
            Button("Start") {
                Task { await store.performComposeAction(.start, on: stack) }
            }
        case .running, .partial:
            Button("Restart") {
                Task { await store.performComposeAction(.restart, on: stack) }
            }
            Button("Stop", role: .destructive) {
                Task { await store.performComposeAction(.stop, on: stack) }
            }
        case .transitioning, .daemonOffline:
            EmptyView()
        }

        if stack.services.count == 1, let onlyService = stack.services.first {
            Button("Logs") {
                ensureWindowOpener()
                store.openConsole(for: stack, service: onlyService)
            }
        } else if !stack.services.isEmpty {
            Menu("Logs") {
                ForEach(stack.services) { svc in
                    Button("\(svc.serviceName) (\(svc.state))") {
                        ensureWindowOpener()
                        store.openConsole(for: stack, service: svc)
                    }
                }
            }
        }

        workspaceLauncherMenuItems(for: stack.workingDirectory)
    }

    @ViewBuilder
    private func workspaceLauncherMenuItems(for directory: String?) -> some View {
        if let dir = directory?.trimmingCharacters(in: .whitespacesAndNewlines), !dir.isEmpty {
            Divider()
            Button("Reveal in Finder") {
                store.openInFinder(folderPath: dir)
            }
            Button("Open in Editor") {
                store.openInIDE(workspacePath: dir)
            }
            Button("Open in Terminal") {
                store.openInTerminal(workspacePath: dir, command: nil)
            }
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            Button {
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            } label: {
                Label("Settings...", systemImage: "gearshape")
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
            }
            .buttonStyle(.borderless)
            .controlSize(.mini)
            .runtimeHoverHighlight(cornerRadius: 4)
            .pointingHandOnHover()

            Spacer()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.borderless)
            .controlSize(.mini)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .runtimeHoverHighlight(cornerRadius: 4)
            .pointingHandOnHover()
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
        case .running: return Color.green
        case .partial: return Color.orange
        case .stopped: return Color.secondary
        case .transitioning: return Color.accentColor
        case .daemonOffline: return Color.secondary
        }
    }
}

struct MenuBarPopoverView_Previews: PreviewProvider {
    static var previews: some View {
        MenuBarPopoverView(store: RuntimeStore())
    }
}
