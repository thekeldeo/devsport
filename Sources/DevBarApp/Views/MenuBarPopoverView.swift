import AppKit
import DevBarCore
import SwiftUI
import UniformTypeIdentifiers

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
                filterBar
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
        .sheet(item: $store.activeSavedProjectDraft) { _ in
            SavedProjectEditorView(store: store)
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

    private var filterBar: some View {
        HStack(spacing: 6) {
            filterChip(
                title: "Docker",
                systemImage: "shippingbox",
                isActive: store.showDockerItems
            ) {
                store.showDockerItems.toggle()
            }
            .help("Show or hide Docker containers, Compose stacks, and container proxies")

            filterChip(
                title: "Running only",
                systemImage: "play.circle",
                isActive: store.showRunningOnly
            ) {
                store.showRunningOnly.toggle()
            }
            .help("Hide stopped history entries")

            Spacer()

            Menu {
                Button("New Project...") {
                    store.activeSavedProjectDraft = SavedProjectEditorDraft()
                }
                Button("Import mprocs.yaml...") {
                    importMprocsYAML()
                }
            } label: {
                Label("Project", systemImage: "plus")
                    .font(.caption)
            }
            .menuStyle(.borderedButton)
            .controlSize(.mini)
            .help("Create a saved project or import mprocs.yaml")
        }
    }

    private func filterChip(
        title: String,
        systemImage: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 10))
                Text(title)
                    .font(.caption2.weight(.medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(isActive ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.10))
            .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
            .overlay(
                Capsule()
                    .strokeBorder(
                        isActive ? Color.accentColor.opacity(0.45) : Color.clear,
                        lineWidth: 1
                    )
            )
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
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
                let projection = store.popoverProjection
                let queryActive = !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

                if projection.isEmpty {
                    emptyDevState
                }

                // 1. Saved Projects first
                if !projection.savedProjects.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Saved Projects")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(projection.savedProjects) { proj in
                            savedProjectCard(proj, queryActive: queryActive)
                        }
                    }
                }

                // 2. Docker Compose stacks (shown when Docker filter is enabled)
                if !projection.composeStacks.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Docker Compose")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(projection.composeStacks) { stack in
                            composeStackRow(stack)
                        }
                    }
                    .padding(8)
                    .background(Color.secondary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                // 3. Unified History below Saved Projects
                if !projection.historyItems.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text("History")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)

                            countBadge(projection.historyItems.count)

                            Spacer()

                            if projection.historyItems.contains(where: { !$0.isRunning }) {
                                Button("Clear Stopped History") {
                                    store.clearStoppedHistory()
                                }
                                .buttonStyle(.borderless)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(projection.historyItems) { row in
                                historyRow(row)
                            }
                        }
                        .padding(8)
                        .background(Color.secondary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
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

    private var emptyDevState: some View {
        VStack(spacing: 6) {
            let hasSearchOrRunningFilter = !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || store.showRunningOnly
            Text(hasSearchOrRunningFilter ? "No matching projects or ports" : "No saved projects or active ports")
                .font(.subheadline.weight(.medium))
            Text(hasSearchOrRunningFilter
                 ? "Try clearing the search query or adjusting the Docker / Running only filters."
                 : "Create a Saved Project or start a local server to see it tracked here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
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

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Button {
                    store.toggleGroup(projection.groupID, kind: .project)
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12, height: 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded ? "Collapse \(project.name)" : "Expand \(project.name)")

                Image(systemName: "square.stack.3d.up.fill")
                    .font(.caption)
                    .foregroundStyle(.tint)

                Text(project.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text("\(projection.runningCount)/\(projection.totalCount)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(projection.runningCount > 0 ? .green : .secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.14))
                    .clipShape(Capsule())

                Spacer(minLength: 4)

                if isBusyProject {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    if projection.runningCount < projection.totalCount {
                        Button("Start All") {
                            Task { await store.startProject(id: project.id) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                    if projection.runningCount > 0 {
                        Button("Stop All") {
                            Task { await store.stopProject(id: project.id) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                Menu {
                    Button("Edit...") {
                        store.activeSavedProjectDraft = SavedProjectEditorDraft(existingProject: project)
                    }
                    Button("Export mprocs.yaml...") {
                        exportMprocsYAML(for: project)
                    }
                    Divider()
                    Button("Delete", role: .destructive) {
                        store.deleteSavedProject(id: project.id)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.caption)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Project actions")
            }

            if isExpanded {
                ForEach(projection.processes) { state in
                    savedProcessRow(state)
                }
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func savedProcessRow(_ state: SavedProjectProcessRuntimeState) -> some View {
        let proc = state.process
        let isBusy = store.busySavedProcessIDs.contains(proc.id)
        let displayPort = state.livePort?.displayPort ?? proc.port.map { ":\($0)" } ?? "—"
        let abbreviatedDir = FolderRuntimeGroup.abbreviateHomePath(proc.workingDirectory)
        let hasLogs = state.isRunning || state.supervisedProcess != nil

        return HStack(spacing: 8) {
            Circle()
                .fill(state.isRunning ? (state.isDocker ? Color.cyan : Color.green) : Color.secondary.opacity(0.45))
                .frame(width: 7, height: 7)

            Text(displayPort)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(state.isRunning ? .primary : .secondary)
                .frame(width: 52, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text(proc.name)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Text("\(proc.command) • \(abbreviatedDir)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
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
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Button("Logs") {
                    ensureWindowOpener()
                    store.openConsole(forSavedProcess: proc)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    Task { await store.restartSavedProcess(proc) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Restart \(proc.name)")

                Button(role: .destructive) {
                    Task { await store.stopSavedProcess(proc) }
                } label: {
                    Image(systemName: "stop.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Stop \(proc.name)")
            } else {
                if hasLogs {
                    Button("Logs") {
                        ensureWindowOpener()
                        store.openConsole(forSavedProcess: proc)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Button("Start") {
                    Task { await store.startSavedProcess(proc) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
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

        return HStack(spacing: 8) {
            Circle()
                .fill(row.isRunning ? (row.isDocker ? Color.cyan : Color.green) : Color.secondary.opacity(0.45))
                .frame(width: 7, height: 7)

            Text(":\(row.port)")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(row.isRunning ? .primary : .secondary)
                .frame(width: 52, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(row.processName)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    if row.isDocker {
                        Text("Docker")
                            .font(.system(size: 9, weight: .medium))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.cyan.opacity(0.15))
                            .foregroundStyle(.cyan)
                            .clipShape(Capsule())
                    }
                }
                if !subtitleParts.isEmpty {
                    Text(subtitleParts.joined(separator: " • "))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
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
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Button("Logs") {
                    ensureWindowOpener()
                    store.openConsole(forHistoryRow: row)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if row.livePort?.source != .composeService {
                    Button {
                        Task { await store.restartHistoryRow(row) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(row.livePort?.isRestartable == false && (row.command ?? "").isEmpty)
                    .help("Restart process")

                    Button(role: .destructive) {
                        Task { await store.stopHistoryRow(row) }
                    } label: {
                        Image(systemName: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Stop process")
                }
            } else {
                Button("Run") {
                    Task { await store.runHistoryRow(row) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .disabled(!row.canRelaunch)
            }

            Menu {
                Button("New Project...") {
                    store.saveHistoryRowAsProject(row)
                }
                if !store.savedProjects.isEmpty {
                    Divider()
                    ForEach(store.savedProjects) { project in
                        Button("Add to \(project.name)") {
                            store.addHistoryRow(row, toProjectID: project.id)
                        }
                    }
                }
            } label: {
                Image(systemName: "plus.square.on.square")
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Add to Saved Project")

            if row.historyItem != nil && !row.isRunning {
                Button(role: .destructive) {
                    store.removeHistoryItem(id: row.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Remove from history")
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - mprocs.yaml Import / Export

    private func importMprocsYAML() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Import mprocs.yaml"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType.yaml, UTType(filenameExtension: "yml")].compactMap { $0 }

        if panel.runModal() == .OK, let url = panel.url {
            do {
                _ = try store.importSavedProject(fromMprocsURL: url)
            } catch {
                store.lastErrorMessage = error.localizedDescription
            }
        }
    }

    private func exportMprocsYAML(for project: SavedProject) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.title = "Export \(project.name) as mprocs.yaml"
        panel.nameFieldStringValue = "mprocs.yaml"
        panel.allowedContentTypes = [UTType.yaml]

        if panel.runModal() == .OK, let url = panel.url {
            do {
                try store.exportSavedProject(id: project.id, toMprocsURL: url)
            } catch {
                store.lastErrorMessage = error.localizedDescription
            }
        }
    }

    private func countBadge(_ count: Int) -> some View {
        Text("\(count)")
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Color.secondary.opacity(0.14))
            .clipShape(Capsule())
    }

    // MARK: - Compose Stack Row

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

    // MARK: - Helpers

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
