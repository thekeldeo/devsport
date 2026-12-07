import AppKit
import DevBarCore
import SwiftUI

struct ProcessConsoleWindowView: View {
    @Bindable var store: RuntimeStore
    @Environment(\.openWindow) private var openWindow

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    var body: some View {
        NavigationSplitView {
            sidebarView
                .navigationSplitViewColumnWidth(min: 280, ideal: 330, max: 440)
        } detail: {
            detailView
        }
        .onAppear {
            store.onOpenConsoleWindow = { [openWindow] in
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "console")
            }
            store.setConsoleWindowOpen(true)
        }
        .onDisappear {
            store.setConsoleWindowOpen(false)
        }
    }

    // MARK: - Sidebar

    private var sidebarView: some View {
        VStack(spacing: 8) {
            Picker("Scope", selection: $store.consoleScope) {
                ForEach(ConsoleProcessScope.allCases, id: \.self) { scope in
                    Text(scope.displayName).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                    TextField("Search PID, name, port, cmd...", text: $store.consoleSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.caption)
                    if !store.consoleSearchQuery.isEmpty {
                        Button {
                            store.consoleSearchQuery = ""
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

                Menu {
                    Picker("Sort By", selection: $store.consoleSortOrder) {
                        ForEach(ConsoleSortOrder.allCases, id: \.self) { order in
                            Text(order.displayName).tag(order)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 24)
                .help("Sort processes (\(store.consoleSortOrder.displayName))")

                Button {
                    Task { await store.refreshNow() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh process inventory")
            }

            List(selection: $store.selectedConsoleTarget) {
                let layout = store.consoleRuntimeLayout
                let queryActive = !store.consoleSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

                ForEach(layout.projects) { group in
                    sidebarGroupSection(group, queryActive: queryActive)
                }

                if !layout.other.isEmpty {
                    Section {
                        EmptyView()
                    } header: {
                        Text("Other")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                    }

                    ForEach(layout.other) { group in
                        sidebarGroupSection(group, queryActive: queryActive)
                    }
                }
            }
            .listStyle(.sidebar)
        }
        .padding(.top, 8)
        .padding(.horizontal, 8)
    }

    private func sidebarGroupSection(_ group: RuntimeGroup, queryActive: Bool) -> some View {
        let itemCount = group.consoleItemCount
        let isExpanded = store.effectiveExpansion(
            for: group.id,
            kind: group.kind,
            hasMatches: itemCount > 0,
            queryActive: queryActive
        )

        return Section {
            if isExpanded {
                ForEach(group.containers) { container in
                    containerSidebarRow(container)
                        .tag(container.target)
                }

                ForEach(group.processes) { proc in
                    processSidebarRow(proc)
                        .tag(ConsoleTarget.hostProcess(pid: proc.pid))
                }
            }
        } header: {
            sidebarSectionHeader(group, itemCount: itemCount, isExpanded: isExpanded)
        }
    }

    private func sidebarSectionHeader(
        _ group: RuntimeGroup,
        itemCount: Int,
        isExpanded: Bool
    ) -> some View {
        Button {
            store.toggleGroup(group.id, kind: group.kind)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 10)

                Image(systemName: sidebarGroupIconName(for: group.kind))
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Text(group.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let branch = group.folder?.worktree?.branch {
                    Text(branch)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text("\(itemCount)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.14))
                    .clipShape(Capsule())
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isExpanded ? "Collapse \(group.title)" : "Expand \(group.title)")
    }

    private func sidebarGroupIconName(for kind: RuntimeGroupKind) -> String {
        switch kind {
        case .project:
            return "folder.fill"
        case .app:
            return "app.fill"
        case .compose:
            return "shippingbox.fill"
        }
    }

    private func containerSidebarRow(_ item: ConsoleSidebarContainerItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "shippingbox.fill")
                    .font(.caption)
                    .foregroundStyle(item.state.lowercased() == "running" ? Color.cyan : Color.secondary)
                Text(item.serviceName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Text(item.state)
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.cyan.opacity(0.14))
                    .foregroundStyle(.cyan)
                    .clipShape(Capsule())
            }
            HStack(spacing: 6) {
                Text(item.projectName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !item.publishedPorts.isEmpty {
                    Text(item.publishedPorts.map { ":\($0)" }.joined(separator: ", "))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func processSidebarRow(_ proc: SystemProcess) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(proc.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                if proc.isSupervised {
                    badgePill("Supervised", tint: .green)
                }

                Spacer(minLength: 4)

                Text("PID \(proc.pid)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                Text("\(proc.formattedCPU) • \(proc.formattedMemory)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)

                if proc.uid == 0 {
                    badgePill("root", tint: .orange)
                }

                Spacer(minLength: 4)

                if !proc.listeningPorts.isEmpty {
                    Text(proc.listeningPorts.prefix(3).map { ":\($0)" }.joined(separator: " "))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.blue)
                }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Detail Console

    @ViewBuilder
    private var detailView: some View {
        if let target = store.selectedConsoleTarget {
            VStack(alignment: .leading, spacing: 0) {
                targetMetadataHeader(target)
                    .padding(12)
                    .background(Color(nsColor: .windowBackgroundColor))

                Divider()

                if let ttyPath = store.logSession.attachedTTYPath {
                    externalTTYBanner(ttyPath: ttyPath)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                }

                if !store.logSession.statusMessages.isEmpty {
                    statusMessagesBanner
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                }

                filterToolbar
                    .padding(12)

                Divider()

                logStreamViewer
            }
        } else {
            ContentUnavailableView(
                "Select a Process or Container",
                systemImage: "terminal",
                description: Text("Choose any running macOS process or Docker container in the sidebar to inspect live Unified Logs, open disk log files, and standard output.")
            )
        }
    }

    @ViewBuilder
    private func targetMetadataHeader(_ target: ConsoleTarget) -> some View {
        switch target {
        case let .hostProcess(pid):
            let proc = store.selectedConsoleProcess
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "terminal.fill")
                        .foregroundStyle(.tint)
                    Text(proc?.name ?? "Process \(pid)")
                        .font(.title3.weight(.semibold))

                    badgePill("PID \(pid)", tint: .secondary)
                    if let proc {
                        badgePill(proc.ownerLabel(), tint: proc.uid == 0 ? .orange : .blue)
                        badgePill("\(proc.formattedCPU) • \(proc.formattedMemory)", tint: .secondary)
                        ForEach(Array(proc.listeningPorts.prefix(4)), id: \.self) { port in
                            badgePill(":\(port)", tint: .green)
                        }
                    }

                    Spacer()

                    if store.relaunchCandidateForSelectedProcess != nil {
                        Button("Relaunch Supervised") {
                            Task { await store.relaunchSelectedProcessSupervised() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    if let proc, proc.uid == getuid() || getuid() == 0 {
                        Button("Terminate", role: .destructive) {
                            Task { await store.terminateSelectedProcess() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                if let commandOrPath = proc?.commandLine ?? proc?.executablePath {
                    Text(commandOrPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }

                HStack(spacing: 8) {
                    if let cwd = proc?.workingDirectory, !cwd.isEmpty {
                        Text("cwd: \(cwd)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Button("Finder") {
                            store.openInFinder(folderPath: cwd)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button("Editor") {
                            store.openInIDE(workspacePath: cwd)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button("Terminal") {
                            store.openInTerminal(workspacePath: cwd, command: nil)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    Spacer()

                    activeSourceBadges
                }
            }

        case let .container(containerID, projectName, serviceName):
            let container = store.selectedConsoleContainer
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "shippingbox.fill")
                        .foregroundStyle(.cyan)
                    Text("\(projectName) / \(serviceName)")
                        .font(.title3.weight(.semibold))

                    badgePill(String(containerID.prefix(12)), tint: .secondary)
                    if let container {
                        badgePill(container.state, tint: container.state.lowercased() == "running" ? .green : .secondary)
                        ForEach(Array(container.publishedPorts.prefix(4)), id: \.self) { port in
                            badgePill(":\(port)", tint: .cyan)
                        }
                    }

                    Spacer()

                    activeSourceBadges
                }

                if let cwd = container?.workingDirectory, !cwd.isEmpty {
                    Text("cwd: \(cwd)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    private var activeSourceBadges: some View {
        HStack(spacing: 4) {
            ForEach(store.logSession.activeSources, id: \.self) { source in
                badgePill(source.displayName, tint: sourceTint(source))
            }
            if let inspection = store.logSession.streamInspection {
                badgePill("FD1: \(inspection.stdout.displayDescription)", tint: .secondary)
            }
        }
    }

    private func externalTTYBanner(ttyPath: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.orange)
            Text("Standard output (FD 1 / FD 2) is attached to external terminal \(ttyPath). Unified Logs continue streaming below.")
                .font(.caption)
            Spacer()
            if store.relaunchCandidateForSelectedProcess != nil {
                Button("Relaunch Supervised") {
                    Task { await store.relaunchSelectedProcessSupervised() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var statusMessagesBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(store.logSession.statusMessages, id: \.self) { msg in
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer()
                }
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var filterToolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                TextField("Filter log messages, subsystem, category...", text: $store.logSearchQuery)
                    .textFieldStyle(.plain)
                    .font(.caption)
                if !store.logSearchQuery.isEmpty {
                    Button {
                        store.logSearchQuery = ""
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

            Picker("Source", selection: $store.logSourceFilter) {
                Text("All Sources").tag(LogSourceFilter.all)
                ForEach(store.logSession.activeSources, id: \.self) { source in
                    Text(source.displayName).tag(LogSourceFilter.specific(source))
                }
            }
            .frame(width: 150)

            Picker("Severity", selection: $store.minimumLogSeverity) {
                ForEach(LogSeverity.allCases, id: \.self) { sev in
                    Text(sev == .debug ? "All (Debug+)" : "\(sev.displayName)+").tag(sev)
                }
            }
            .frame(width: 130)

            Button {
                store.isLogTailPaused.toggle()
            } label: {
                Label(
                    store.isLogTailPaused ? "Resume" : "Pause",
                    systemImage: store.isLogTailPaused ? "play.fill" : "pause.fill"
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(store.isLogTailPaused ? "Resume auto-scrolling to latest entries" : "Pause auto-scrolling while inspecting earlier lines")

            Button {
                let text = store.formattedVisibleLogsForClipboard()
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(text, forType: .string)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.filteredConsoleLogEntries.isEmpty)

            Button {
                store.clearConsoleLogs()
            } label: {
                Label("Clear", systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.logSession.entries.isEmpty)
        }
    }

    private var logStreamViewer: some View {
        let entries = store.filteredConsoleLogEntries
        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                if entries.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.logSession.entries.isEmpty
                             ? "Waiting for log entries..."
                             : "No log entries match the current filters.")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                } else {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(entries) { entry in
                            logRow(entry)
                                .id(entry.sequence)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onChange(of: entries.last?.sequence) { _, lastSequence in
                guard !store.isLogTailPaused, let lastSequence else { return }
                proxy.scrollTo(lastSequence, anchor: .bottom)
            }
        }
    }

    private func logRow(_ entry: LogEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Self.timestampFormatter.string(from: entry.timestamp))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)

            Text(entry.source.shortBadgeLabel)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(sourceTint(entry.source).opacity(0.14))
                .foregroundStyle(sourceTint(entry.source))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .fixedSize(horizontal: true, vertical: false)

            Text(entry.severity.displayName)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .frame(width: 48, alignment: .leading)
                .foregroundStyle(severityColor(entry.severity))

            if let subsystem = entry.subsystem {
                let meta = entry.category.map { "\(subsystem):\($0)" } ?? subsystem
                Text("[\(meta)]")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Text(entry.message.isEmpty ? " " : entry.message)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(entry.severity >= .error ? severityColor(entry.severity) : .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Styling Helpers

    private func badgePill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14))
            .foregroundStyle(tint)
            .clipShape(Capsule())
    }

    private func sourceTint(_ source: LogSourceKind) -> Color {
        switch source {
        case .unifiedLog: return .purple
        case .file: return .blue
        case .supervised: return .green
        case .docker: return .cyan
        }
    }

    private func severityColor(_ severity: LogSeverity) -> Color {
        switch severity {
        case .debug: return .secondary
        case .info: return .blue
        case .default: return .primary
        case .error: return .orange
        case .fault: return .red
        }
    }
}
