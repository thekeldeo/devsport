import AppKit
import DevBarCore
import SwiftUI
import UniformTypeIdentifiers

struct ProcessConsoleWindowView: View {
    @Bindable var store: RuntimeStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationSplitView {
            ConsoleSidebarView(
                store: store,
                onImportMprocs: importMprocsYAML,
                onExportMprocs: exportMprocsYAML
            )
            .navigationSplitViewColumnWidth(min: 240, ideal: 310, max: 440)
        } detail: {
            detailView
        }
        .frame(minWidth: 680, minHeight: 460)
        .onAppear {
            store.onOpenConsoleWindow = { [openWindow] in
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "console")
            }
            store.setConsoleWindowOpen(true)
        }
        #if CONSOLE_BENCHMARK
        .onChange(of: store.consoleTab) { ConsoleTrace.event("TabUpdate") }
        .onChange(of: store.consoleSearchQuery) { ConsoleTrace.event("InputUpdate") }
        .onChange(of: store.refreshCount) { ConsoleTrace.event("SidebarUpdate") }
        #endif
        .onDisappear {
            store.setConsoleWindowOpen(false)
        }
        .sheet(item: $store.activeSavedProjectDraft) { _ in
            SavedProjectEditorView(store: store)
        }
    }

    // MARK: - Detail Console

    @ViewBuilder
    private var detailView: some View {
        if store.selectedConsoleItems.count >= 2 {
            multiSelectionDetailView(items: store.selectedConsoleItems)
                .background(M3Color.surface)
        } else if let target = store.selectedConsoleTarget {
            VStack(alignment: .leading, spacing: 0) {
                targetMetadataHeader(target)
                    .padding(M3Spacing.md)
                    .background(M3Color.surfaceContainerLow)

                M3Divider()

                if let ttyPath = store.logMetadata.attachedTTYPath {
                    externalTTYBanner(ttyPath: ttyPath)
                        .padding(.horizontal, M3Spacing.md)
                        .padding(.top, M3Spacing.sm)
                }

                if !store.logMetadata.statusMessages.isEmpty {
                    statusMessagesBanner
                        .padding(.horizontal, M3Spacing.md)
                        .padding(.top, M3Spacing.sm)
                }

                if let aiStatus = store.aiExportStatusMessage {
                    aiExportStatusBanner(aiStatus)
                        .padding(.horizontal, M3Spacing.md)
                        .padding(.top, M3Spacing.sm)
                }

                ConsoleFilterToolbarView(store: store)
                    .padding(.horizontal, M3Spacing.md)
                    .padding(.vertical, M3Spacing.sm)
                    .background(M3Color.surfaceContainer)

                M3Divider()

                ConsoleLogStreamView(store: store)
            }
            .background(M3Color.surface)
        } else if let selectedSaved = store.selectedSavedProcessState {
            stoppedSavedProcessDetailView(
                project: selectedSaved.project,
                state: selectedSaved.state
            )
            .background(M3Color.surface)
        } else {
            ContentUnavailableView(
                "Select a Process or Container",
                systemImage: "terminal",
                description: Text("Choose a Saved Project process, running macOS process, or Docker container in the sidebar to inspect logs and manage projects.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(M3Color.surface)
        }
    }

    private func stoppedSavedProcessDetailView(
        project: SavedProject,
        state: SavedProjectProcessRuntimeState
    ) -> some View {
        let proc = state.process
        let isBusy = store.busySavedProcessIDs.contains(proc.id)
        let retainedLines = state.supervisedProcess?.logLines ?? []
        let canStart = !proc.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !proc.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: M3Spacing.sm) {
                M3FlowLayout(horizontalSpacing: M3Spacing.sm, verticalSpacing: M3Spacing.xs) {
                    HStack(spacing: M3Spacing.xs) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .foregroundStyle(M3Color.primary)
                        Text(proc.name)
                            .font(M3Typography.titleLarge)
                            .foregroundStyle(M3Color.onSurface)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    M3Badge(text: project.name, tone: .primary)
                    if let sup = state.supervisedProcess {
                        let exitSuffix = sup.exitCode.map { " (\($0))" } ?? ""
                        M3Badge(
                            text: "\(sup.state.rawValue.capitalized)\(exitSuffix)",
                            tone: sup.state == .failed ? .error : .neutral
                        )
                    } else {
                        M3Badge(text: "Stopped", tone: .neutral)
                    }
                    if let port = proc.port {
                        M3Badge(text: ":\(port)", tone: .neutral, isMonospaced: true)
                    }

                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Button("Start") {
                            Task { await store.startSavedProcess(proc) }
                        }
                        .m3Button(.filled, density: .small)
                        .disabled(!canStart)
                    }

                    Button("Edit Project...") {
                        store.activeSavedProjectDraft = SavedProjectEditorDraft(existingProject: project)
                    }
                    .m3Button(.outlined, density: .small)

                    Button("Remove from Project") {
                        store.removeSavedProcesses([.savedProcess(projectID: project.id, processID: proc.id)])
                    }
                    .m3Button(.destructiveTonal, density: .small)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: M3Spacing.xs) {
                        Text("cmd:")
                            .font(M3Typography.monoBody.weight(.semibold))
                            .foregroundStyle(M3Color.onSurfaceVariant)
                        Text(proc.command.isEmpty ? "(none)" : proc.command)
                            .font(M3Typography.monoBody)
                            .foregroundStyle(M3Color.onSurface)
                            .textSelection(.enabled)
                    }

                    M3FlowLayout(horizontalSpacing: M3Spacing.xs, verticalSpacing: M3Spacing.xs) {
                        Text("cwd: \(proc.workingDirectory.isEmpty ? "(none)" : proc.workingDirectory)")
                            .font(M3Typography.monoCaption)
                            .foregroundStyle(M3Color.onSurfaceVariant)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if !proc.workingDirectory.isEmpty {
                            Button("Finder") {
                                store.openInFinder(folderPath: proc.workingDirectory)
                            }
                            .m3Button(.outlined, density: .mini)

                            Button("Editor") {
                                store.openInIDE(workspacePath: proc.workingDirectory)
                            }
                            .m3Button(.outlined, density: .mini)

                            Button("Terminal") {
                                store.openInTerminal(workspacePath: proc.workingDirectory, command: nil)
                            }
                            .m3Button(.outlined, density: .mini)
                        }
                    }
                }
            }
            .padding(M3Spacing.md)
            .background(M3Color.surfaceContainerLow)

            M3Divider()

            if retainedLines.isEmpty {
                ContentUnavailableView(
                    "Process Stopped",
                    systemImage: "play.circle",
                    description: Text("Click Start to launch this process under DevBar supervision and stream its output here.")
                )
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        M3SectionHeader("Retained Supervised Logs", count: retainedLines.count)
                    }
                    .padding(.horizontal, M3Spacing.md)
                    .padding(.vertical, M3Spacing.sm)
                    .background(M3Color.surfaceContainer)

                    M3Divider()

                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(retainedLines.enumerated()), id: \.offset) { _, line in
                                Text(line.isEmpty ? " " : line)
                                    .font(M3Typography.monoBody)
                                    .foregroundStyle(M3Color.onSurface)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(M3Spacing.md)
                    }
                    .background(M3Color.surfaceContainerLowest)
                }
            }
        }
    }

    private func multiSelectionDetailView(items: Set<ConsoleSidebarItem>) -> some View {
        let summary = SelectionSummary(items: items, store: store)
        let logTargets = store.selectedLogTargets

        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: M3Spacing.sm) {
                M3FlowLayout(horizontalSpacing: M3Spacing.sm, verticalSpacing: M3Spacing.xs) {
                    HStack(spacing: M3Spacing.xs) {
                        Image(systemName: "checklist")
                            .font(.title3)
                            .foregroundStyle(M3Color.primary)
                        Text("\(items.count) Items Selected")
                            .font(M3Typography.titleMedium)
                            .foregroundStyle(M3Color.onSurface)
                            .lineLimit(1)
                    }

                    if !summary.savedEntries.isEmpty {
                        M3Badge(text: "\(summary.savedEntries.count) saved", tone: .primary)
                    }
                    if !summary.hostProcesses.isEmpty {
                        M3Badge(
                            text: "\(summary.hostProcesses.count) live",
                            tone: .success
                        )
                    }
                    if !summary.containers.isEmpty {
                        M3Badge(
                            text: "\(summary.containers.count) container\(summary.containers.count == 1 ? "" : "s")",
                            tone: .tertiary
                        )
                    }
                }

                M3FlowLayout(horizontalSpacing: M3Spacing.xs, verticalSpacing: M3Spacing.xs) {
                    if !summary.stoppedSavedRefs.isEmpty {
                        Button("Start") {
                            Task { await store.startSavedProcesses(summary.stoppedSavedRefs) }
                        }
                        .m3Button(.filled, density: .mini)
                    }
                    if !summary.runningSavedRefs.isEmpty {
                        Button("Stop") {
                            Task { await store.stopSavedProcesses(summary.runningSavedRefs) }
                        }
                        .m3Button(.outlined, density: .mini)
                    }
                    if !summary.terminableHostPIDs.isEmpty {
                        Button("Terminate") {
                            Task { await store.terminateHostProcesses(summary.terminableHostPIDs) }
                        }
                        .m3Button(.destructiveTonal, density: .mini)
                    }
                    if !summary.hostProcesses.isEmpty {
                        Button {
                            store.openCreateProjectEditor(fromHostProcesses: summary.hostProcesses)
                        } label: {
                            Label("Save Project...", systemImage: "folder.badge.plus")
                        }
                        .m3Button(.tonal, density: .mini)

                        if !store.savedProjects.isEmpty {
                            Menu {
                                ForEach(store.savedProjects) { project in
                                    Button(project.name) {
                                        store.addHostProcesses(summary.hostProcesses, toProjectID: project.id)
                                    }
                                }
                            } label: {
                                M3MenuPillLabel(title: "Add to Project", variant: .outlined, density: .mini)
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                    }
                    if !summary.savedRefs.isEmpty {
                        if store.savedProjects.count > 1 {
                            Menu {
                                ForEach(store.savedProjects) { project in
                                    Button(project.name) {
                                        store.moveSavedProcesses(items, toProjectID: project.id)
                                    }
                                }
                            } label: {
                                M3MenuPillLabel(title: "Move", variant: .outlined, density: .mini)
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                        Button("Remove") {
                            store.removeSavedProcesses(items)
                        }
                        .m3Button(.destructiveTonal, density: .mini)
                    }
                    if summary.hasIgnorableLiveItems {
                        Button("Ignore") {
                            store.ignoreConsoleItems(items)
                        }
                        .m3Button(.outlined, density: .mini)
                    }
                    if summary.hasIgnoredLiveItems {
                        Button("Un-ignore") {
                            store.unignoreConsoleItems(items)
                        }
                        .m3Button(.outlined, density: .mini)
                    }
                }

                if !logTargets.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: M3Spacing.xs) {
                            ForEach(logTargets) { descriptor in
                                serviceMuteChip(descriptor)
                            }
                        }
                    }
                }
            }
            .padding(M3Spacing.md)
            .background(M3Color.surfaceContainerLow)

            M3Divider()

            if !store.logMetadata.statusMessages.isEmpty {
                statusMessagesBanner
                    .padding(.horizontal, M3Spacing.md)
                    .padding(.top, M3Spacing.sm)
            }

            if let aiStatus = store.aiExportStatusMessage {
                aiExportStatusBanner(aiStatus)
                    .padding(.horizontal, M3Spacing.md)
                    .padding(.top, M3Spacing.sm)
            }

            ConsoleFilterToolbarView(store: store)
                .padding(.horizontal, M3Spacing.md)
                .padding(.vertical, M3Spacing.sm)
                .background(M3Color.surfaceContainer)

            M3Divider()

            if logTargets.isEmpty && !store.hasLogEntries {
                ContentUnavailableView(
                    "No Active Log Streams",
                    systemImage: "checklist",
                    description: Text("The selected saved processes are currently stopped with no retained logs. Click Start above to stream their output here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ConsoleLogStreamView(store: store)
            }
        }
    }

    private func serviceMuteChip(_ descriptor: ProcessLogTargetDescriptor) -> some View {
        let isMuted = store.isLogTargetMuted(descriptor.targetID)
        let color = serviceToneColor(for: descriptor.colorIndex)
        return Button {
            store.toggleMutedLogTarget(descriptor.targetID)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(isMuted ? M3Color.outline : color)
                    .frame(width: 7, height: 7)
                Text(descriptor.serviceLabel)
                    .font(M3Typography.labelMedium)
                    .strikethrough(isMuted)
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 9))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(isMuted ? M3Color.surfaceContainerHigh : color.opacity(0.14))
            .foregroundStyle(isMuted ? M3Color.onSurfaceVariant : M3Color.onSurface)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(isMuted ? M3Color.outlineVariant : color.opacity(0.45), lineWidth: 1)
            )
            .opacity(isMuted ? 0.65 : 1.0)
        }
        .buttonStyle(.plain)
        .help(isMuted ? "Unmute \(descriptor.serviceLabel) logs" : "Mute \(descriptor.serviceLabel) logs")
    }

    @ViewBuilder
    private func targetMetadataHeader(_ target: ConsoleTarget) -> some View {
        switch target {
        case let .hostProcess(pid):
            let proc = store.selectedConsoleProcess
            VStack(alignment: .leading, spacing: M3Spacing.xs) {
                M3FlowLayout(horizontalSpacing: M3Spacing.sm, verticalSpacing: M3Spacing.xs) {
                    HStack(spacing: M3Spacing.xs) {
                        Image(systemName: "terminal.fill")
                            .foregroundStyle(M3Color.primary)
                        Text(proc?.name ?? "Process \(pid)")
                            .font(M3Typography.titleLarge)
                            .foregroundStyle(M3Color.onSurface)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    M3Badge(text: "PID \(pid)", tone: .neutral, isMonospaced: true)
                    if let proc {
                        M3Badge(text: proc.ownerLabel(), tone: proc.uid == 0 ? .warning : .primary)
                        M3Badge(text: "\(proc.formattedCPU) • \(proc.formattedMemory)", tone: .neutral, isMonospaced: true)
                        ForEach(Array(proc.listeningPorts.prefix(4)), id: \.self) { port in
                            M3Badge(text: ":\(port)", tone: .success, isMonospaced: true)
                        }
                    }

                    if store.relaunchCandidateForSelectedProcess != nil {
                        Button("Relaunch Supervised") {
                            Task { await store.relaunchSelectedProcessSupervised() }
                        }
                        .m3Button(.filled, density: .small)
                    }

                    if let proc, proc.uid == getuid() || getuid() == 0 {
                        Button("Terminate") {
                            Task { await store.terminateSelectedProcess() }
                        }
                        .m3Button(.destructiveTonal, density: .small)
                    }
                }

                if let commandOrPath = store.resolvedCommandForSelectedProcess {
                    Text(commandOrPath)
                        .font(M3Typography.monoBody)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }

                M3FlowLayout(horizontalSpacing: M3Spacing.xs, verticalSpacing: M3Spacing.xs) {
                    if let cwd = proc?.workingDirectory, !cwd.isEmpty {
                        Text("cwd: \(cwd)")
                            .font(M3Typography.monoCaption)
                            .foregroundStyle(M3Color.onSurfaceVariant)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Button("Finder") {
                            store.openInFinder(folderPath: cwd)
                        }
                        .m3Button(.outlined, density: .mini)

                        Button("Editor") {
                            store.openInIDE(workspacePath: cwd)
                        }
                        .m3Button(.outlined, density: .mini)

                        Button("Terminal") {
                            store.openInTerminal(workspacePath: cwd, command: nil)
                        }
                        .m3Button(.outlined, density: .mini)
                    }

                    activeSourceBadges
                }
            }

        case let .container(containerID, projectName, serviceName):
            let container = store.selectedConsoleContainer
            VStack(alignment: .leading, spacing: M3Spacing.xs) {
                M3FlowLayout(horizontalSpacing: M3Spacing.sm, verticalSpacing: M3Spacing.xs) {
                    HStack(spacing: M3Spacing.xs) {
                        Image(systemName: "shippingbox.fill")
                            .foregroundStyle(M3Color.tertiary)
                        Text("\(projectName) / \(serviceName)")
                            .font(M3Typography.titleLarge)
                            .foregroundStyle(M3Color.onSurface)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    M3Badge(text: String(containerID.prefix(12)), tone: .neutral, isMonospaced: true)
                    if let container {
                        M3Badge(
                            text: container.state,
                            tone: container.state.lowercased() == "running" ? .success : .neutral
                        )
                        ForEach(Array(container.publishedPorts.prefix(4)), id: \.self) { port in
                            M3Badge(text: ":\(port)", tone: .tertiary, isMonospaced: true)
                        }
                    }

                    activeSourceBadges
                }

                if let cwd = container?.workingDirectory, !cwd.isEmpty {
                    Text("cwd: \(cwd)")
                        .font(M3Typography.monoCaption)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    private var activeSourceBadges: some View {
        HStack(spacing: 4) {
            ForEach(store.logMetadata.activeSources, id: \.self) { source in
                M3Badge(text: source.displayName, tone: sourceTone(source))
            }
            if let inspection = store.logMetadata.streamInspection {
                M3Badge(text: "FD1: \(inspection.stdout.displayDescription)", tone: .neutral)
            }
        }
    }

    private func externalTTYBanner(ttyPath: String) -> some View {
        let detail = store.logMetadata.targets.first?.stdoutOnly == true
            ? "Relaunch Supervised to capture stdout."
            : store.processLogsOnly
            ? "System com.apple.* logs are filtered. Relaunch Supervised to capture full stdout/stderr."
            : "Unified Logs continue streaming below."
        return M3Banner(
            tone: .warning,
            systemImage: "info.circle.fill",
            message: "Process output is attached to external terminal \(ttyPath). \(detail)",
            trailingAction: {
                if store.relaunchCandidateForSelectedProcess != nil {
                    Button("Relaunch Supervised") {
                        Task { await store.relaunchSelectedProcessSupervised() }
                    }
                    .m3Button(.filled, density: .mini)
                }
            }
        )
    }

    private var statusMessagesBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(store.logMetadata.statusMessages, id: \.self) { msg in
                HStack(spacing: M3Spacing.xs) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                    Text(msg)
                        .font(M3Typography.bodySmall)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                        .lineLimit(2)
                    Spacer()
                }
            }
        }
        .m3Card(elevation: .low, padding: M3Spacing.sm, cornerRadius: M3Shape.small)
    }

    private func aiExportStatusBanner(_ message: String) -> some View {
        M3Banner(
            tone: .primary,
            systemImage: "sparkles",
            message: message,
            trailingAction: {
                Button {
                    store.aiExportStatusMessage = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .m3Button(.icon, density: .mini)
                .help("Dismiss")
            }
        )
    }

    private func copyToPasteboard(_ text: String) {
        copyStringToPasteboard(text)
    }

    private func serviceToneColor(for index: Int) -> Color {
        consoleServiceToneColor(for: index)
    }

    private func structuredTokenColor(_ kind: StructuredTokenKind) -> Color {
        consoleStructuredTokenColor(kind)
    }

    // MARK: - Styling Helpers

    private func sourceTone(_ source: LogSourceKind) -> M3Tone {
        consoleSourceTone(source)
    }

    private func severityColor(_ severity: LogSeverity) -> Color {
        consoleSeverityColor(severity)
    }

    // MARK: - Import / Export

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
}

// MARK: - Shared Helpers

func copyStringToPasteboard(_ text: String) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
}

func consoleServiceToneColor(for index: Int) -> Color {
    let palette: [Color] = [
        M3Color.primary,
        M3Color.tertiary,
        M3Color.success,
        M3Color.warning,
        M3Color.unifiedLog,
        M3Color.secondary
    ]
    return palette[abs(index) % palette.count]
}

func consoleStructuredTokenColor(_ kind: StructuredTokenKind) -> Color {
    switch kind {
    case .key: return M3Color.primary
    case .string: return M3Color.success
    case .number: return M3Color.tertiary
    case .booleanNull: return M3Color.warning
    case .keyword: return M3Color.unifiedLog
    case .punctuation: return M3Color.onSurfaceVariant
    case .plain: return M3Color.onSurface
    }
}

func consoleSourceTone(_ source: LogSourceKind) -> M3Tone {
    switch source {
    case .unifiedLog: return .unifiedLog
    case .file: return .primary
    case .supervised: return .success
    case .docker: return .tertiary
    }
}

func consoleSeverityColor(_ severity: LogSeverity) -> Color {
    switch severity {
    case .debug: return M3Color.onSurfaceVariant
    case .info: return M3Color.primary
    case .default: return M3Color.onSurface
    case .error: return M3Color.warning
    case .fault: return M3Color.error
    }
}

private struct SelectionSummary {
    struct SavedEntry {
        let item: ConsoleSidebarItem
        let project: SavedProject
        let process: SavedProjectProcess
        let isRunning: Bool
    }

    let savedEntries: [SavedEntry]
    let hostProcesses: [SystemProcess]
    let containers: [ConsoleSidebarContainerItem]
    let hasIgnorableLiveItems: Bool
    let hasIgnoredLiveItems: Bool
    let workspaceDirectories: [String]

    var savedRefs: [(projectID: UUID, processID: UUID)] {
        savedEntries.map { ($0.project.id, $0.process.id) }
    }

    var runningSavedRefs: [(projectID: UUID, processID: UUID)] {
        savedEntries.filter(\.isRunning).map { ($0.project.id, $0.process.id) }
    }

    var stoppedSavedRefs: [(projectID: UUID, processID: UUID)] {
        savedEntries.filter { !$0.isRunning }.map { ($0.project.id, $0.process.id) }
    }

    var terminableHostPIDs: [Int32] {
        let currentUID = getuid()
        return hostProcesses
            .filter { currentUID == 0 || $0.uid == currentUID }
            .map(\.pid)
    }

    @MainActor
    init(items: Set<ConsoleSidebarItem>, store: RuntimeStore) {
        var saved: [SavedEntry] = []
        var hosts: [SystemProcess] = []
        var conts: [ConsoleSidebarContainerItem] = []
        var ignorable = false
        var ignored = false
        var dirs: [String] = []
        var seenDirs = Set<String>()

        func appendDir(_ raw: String?) {
            guard let raw else { return }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seenDirs.insert(trimmed).inserted else { return }
            dirs.append(trimmed)
        }

        for item in items {
            switch item {
            case let .savedProcess(projectID, processID):
                if let project = store.savedProjects.first(where: { $0.id == projectID }),
                   let proc = project.processes.first(where: { $0.id == processID }) {
                    let livePort = store.matchingLivePort(for: proc)
                    let sup = store.matchingSupervisedProcess(for: proc)
                    let running = livePort != nil || sup?.state == .running || sup?.state == .starting
                    saved.append(SavedEntry(item: item, project: project, process: proc, isRunning: running))
                    appendDir(proc.workingDirectory)
                }
            case let .hostProcess(pid):
                if let proc = store.resolveHostProcess(pid: pid) {
                    hosts.append(proc)
                    if store.isIgnored(proc) {
                        ignored = true
                    } else {
                        ignorable = true
                    }
                    appendDir(proc.workingDirectory)
                }
            case let .container(containerID, projectName, serviceName):
                let matched = store.filteredConsoleContainers.first { $0.containerID == containerID }
                    ?? store.activeComposeStacks.lazy.flatMap { stack in
                        stack.services.map { svc in
                            ConsoleSidebarContainerItem(
                                containerID: svc.containerID,
                                projectName: stack.projectName,
                                serviceName: svc.serviceName,
                                state: svc.state,
                                publishedPorts: svc.publishedPorts,
                                workingDirectory: stack.workingDirectory
                            )
                        }
                    }.first { $0.containerID == containerID }
                    ?? ConsoleSidebarContainerItem(
                        containerID: containerID,
                        projectName: projectName,
                        serviceName: serviceName,
                        state: "unknown",
                        workingDirectory: ""
                    )
                conts.append(matched)
                if store.isIgnored(matched) {
                    ignored = true
                } else {
                    ignorable = true
                }
                appendDir(matched.workingDirectory)
            }
        }

        self.savedEntries = saved.sorted {
            $0.process.name.localizedCaseInsensitiveCompare($1.process.name) == .orderedAscending
        }
        self.hostProcesses = hosts.sorted { $0.pid < $1.pid }
        self.containers = conts.sorted {
            $0.serviceName.localizedCaseInsensitiveCompare($1.serviceName) == .orderedAscending
        }
        self.hasIgnorableLiveItems = ignorable
        self.hasIgnoredLiveItems = ignored
        self.workspaceDirectories = dirs
    }
}

// MARK: - Isolated Sidebar View

private struct ConsoleSidebarView: View {
    private final class Expansion: ObservableObject {
        @Published var active = false
    }
    @StateObject private var searchExpansion = Expansion()
    @Bindable var store: RuntimeStore
    let onImportMprocs: () -> Void
    let onExportMprocs: (SavedProject) -> Void

    var body: some View {
        VStack(spacing: M3Spacing.sm) {
            M3SegmentedControl(
                options: Array(RuntimeTab.allCases),
                selection: $store.consoleTab,
                title: \.displayName
            )

            HStack(spacing: M3Spacing.xs) {
                M3SearchField(
                    placeholder: "Search PID, name, port, cmd...",
                    text: $store.consoleSearchQuery
                )

                Menu {
                    Picker("Sort By", selection: $store.consoleSortOrder) {
                        ForEach(ConsoleSortOrder.allCases, id: \.self) { order in
                            Text(order.displayName).tag(order)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(M3Typography.labelMedium)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                        .frame(width: 26, height: 26)
                        .background(M3Color.surfaceContainerHigh)
                        .clipShape(Circle())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sort processes (\(store.consoleSortOrder.displayName))")

                Button {
                    Task { await store.refreshNow() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .m3Button(.icon, density: .small)
                .help("Refresh process inventory")
            }

            HStack(spacing: M3Spacing.xs) {
                Menu {
                    Button("New Project...") {
                        store.activeSavedProjectDraft = SavedProjectEditorDraft()
                    }
                    Button("Import mprocs.yaml...") {
                        onImportMprocs()
                    }
                } label: {
                    M3MenuPillLabel(title: "Project", systemImage: "plus", variant: .tonal, density: .mini)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Create a Saved Project or import mprocs.yaml")

                Spacer()

                M3FilterChip(
                    title: "Show Ignored",
                    systemImage: store.showIgnoredConsoleItems ? "eye" : "eye.slash",
                    isActive: store.showIgnoredConsoleItems,
                    badgeCount: store.ignoredProcessRules.isEmpty ? nil : store.ignoredProcessRules.count
                ) {
                    store.showIgnoredConsoleItems.toggle()
                }
                .disabled(store.ignoredProcessRules.isEmpty && !store.showIgnoredConsoleItems)
                .help("Temporarily reveal ignored processes and containers in the sidebar")
            }

            if let errorMessage = store.lastErrorMessage {
                M3Banner(
                    tone: .warning,
                    systemImage: "exclamationmark.triangle.fill",
                    message: errorMessage,
                    onDismiss: { store.lastErrorMessage = nil }
                )
            }

            // Avoid constructing an AppKit table just to display an empty state.
            let savedProjects = store.consoleSavedProjects
            let layout = store.consoleRuntimeLayout
            let queryActive = !store.consoleSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let expandMatches = queryActive && (searchExpansion.active || !store.hasLogEntries)
            if savedProjects.isEmpty && layout.projects.isEmpty && layout.other.isEmpty {
                VStack(spacing: M3Spacing.xs) {
                    Image(systemName: queryActive ? "line.3.horizontal.decrease.circle" : store.consoleTab.systemImage)
                        .font(.system(size: 20))
                        .foregroundStyle(M3Color.onSurfaceVariant.opacity(0.65))
                    Text(queryActive ? "No matching processes" : "No processes in \(store.consoleTab.displayName)")
                        .font(M3Typography.labelMedium)
                        .foregroundStyle(M3Color.onSurface)
                    Text(queryActive
                         ? "Try clearing the search query."
                         : "Switch tabs or create a Saved Project to get started.")
                        .font(M3Typography.bodySmall)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, M3Spacing.lg)
                .padding(.horizontal, M3Spacing.sm)
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                List(selection: $store.selectedConsoleItems) {
                    if !savedProjects.isEmpty {
                        Section {
                            ForEach(savedProjects) { projection in
                                savedProjectRows(projection, queryActive: expandMatches)
                            }
                        } header: {
                            Text("Saved Projects")
                                .font(M3Typography.labelSmall)
                                .foregroundStyle(M3Color.onSurfaceVariant)
                                .textCase(.uppercase)
                        }
                    }

                    if !layout.projects.isEmpty {
                        Section {
                            ForEach(layout.projects) { group in
                                sidebarGroupRows(group, queryActive: expandMatches)
                            }
                        } header: {
                            Text("Workspaces")
                                .font(M3Typography.labelSmall)
                                .foregroundStyle(M3Color.onSurfaceVariant)
                                .textCase(.uppercase)
                        }
                    }

                    if !layout.other.isEmpty {
                        Section {
                            ForEach(layout.other) { group in
                                sidebarGroupRows(group, queryActive: expandMatches)
                            }
                        } header: {
                            Text("Other")
                                .font(M3Typography.labelSmall)
                                .foregroundStyle(M3Color.onSurfaceVariant)
                                .textCase(.uppercase)
                        }
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .onDeleteCommand {
                    performDeleteKeyAction(on: store.selectedConsoleItems)
                }
            }
        }
        .padding(.top, M3Spacing.sm)
        .padding(.horizontal, M3Spacing.sm)
        .background(M3Color.surfaceContainerLow)
        // A live list competes with the text field for a display pass.
        // During opening, expand immediately to avoid a second list update
        // during the inventory scan and initial log layout.
        .task(id: !store.consoleSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            if store.consoleSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if searchExpansion.active { searchExpansion.active = false }
            } else {
                if store.hasLogEntries { try? await Task.sleep(for: .milliseconds(35)) }
                if !Task.isCancelled { searchExpansion.active = true }
            }
        }
    }

    @ViewBuilder
    private func savedProjectRows(_ projection: SavedProjectProjection, queryActive: Bool) -> some View {
        let project = projection.project
        let isExpanded = store.effectiveExpansion(
            for: projection.groupID,
            kind: .project,
            hasMatches: !projection.processes.isEmpty,
            queryActive: queryActive
        )
        let folderNames = Set(
            projection.processes.compactMap { state -> String? in
                let dir = state.process.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !dir.isEmpty else { return nil }
                let last = URL(fileURLWithPath: dir).lastPathComponent
                return (last.isEmpty || last == "/") ? nil : last
            }
        )
        let showFolderLabel = folderNames.count > 1 || (
            folderNames.count == 1
                && folderNames.first?.caseInsensitiveCompare(project.name) != .orderedSame
        )

        savedProjectHeader(projection, isExpanded: isExpanded)

        if isExpanded {
            if projection.processes.isEmpty {
                Text("Drop processes here to add")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 14)
                    .padding(.vertical, 4)
                    .dropDestination(for: ConsoleDragPayload.self) { payloads, _ in
                        handleDrop(payloads, ontoProjectID: project.id, beforeProcessID: nil)
                    } isTargeted: { isTargeted in
                        store.consoleDropTargetedProjectID = isTargeted ? project.id : (store.consoleDropTargetedProjectID == project.id ? nil : store.consoleDropTargetedProjectID)
                    }
            } else {
                ForEach(projection.processes) { state in
                    let item = ConsoleSidebarItem.savedProcess(projectID: project.id, processID: state.process.id)
                    savedProcessSidebarRow(
                        project: project,
                        state: state,
                        showFolderLabel: showFolderLabel
                    )
                    .padding(.leading, 14)
                    .tag(item)
                    .draggable(dragPayload(for: item))
                    .dropDestination(for: ConsoleDragPayload.self) { payloads, _ in
                        handleDrop(payloads, ontoProjectID: project.id, beforeProcessID: state.process.id)
                    } isTargeted: { isTargeted in
                        store.consoleDropTargetedProcessID = isTargeted
                            ? state.process.id
                            : (store.consoleDropTargetedProcessID == state.process.id ? nil : store.consoleDropTargetedProcessID)
                    }
                    .contextMenu {
                        savedProcessContextMenu(for: item, project: project, state: state)
                    }
                }
            }
        }
    }

    private func savedProjectHeader(_ projection: SavedProjectProjection, isExpanded: Bool) -> some View {
        let project = projection.project
        let isBusy = store.busySavedProjectIDs.contains(project.id)
        let isDropTarget = store.consoleDropTargetedProjectID == project.id
        let selectionState = store.consoleSavedProjectSelectionState(projection)

        let backgroundColor: Color = if isDropTarget {
            M3Color.primaryContainer.opacity(0.6)
        } else {
            switch selectionState {
            case .all:
                M3Color.primaryContainer.opacity(0.65)
            case .partial:
                M3Color.primaryContainer.opacity(0.32)
            case .none:
                Color.clear
            }
        }
        let borderColor: Color = if isDropTarget {
            M3Color.primary
        } else {
            switch selectionState {
            case .all:
                M3Color.primary.opacity(0.75)
            case .partial:
                M3Color.primary.opacity(0.4)
            case .none:
                Color.clear
            }
        }

        return HStack(spacing: M3Spacing.xs) {
            Button {
                store.toggleGroup(projection.groupID, kind: .project)
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(M3Color.onSurfaceVariant)
                    .frame(width: 14, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Collapse \(project.name)" : "Expand \(project.name)")

            Button {
                if projection.processes.isEmpty {
                    store.toggleGroup(projection.groupID, kind: .project)
                } else {
                    let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    let additive = flags.contains(.command) || flags.contains(.shift)
                    store.selectSavedProject(projection, additive: additive)
                }
            } label: {
                HStack(spacing: M3Spacing.xs) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.caption2)
                        .foregroundStyle(M3Color.primary)

                    Text(project.name)
                        .font(M3Typography.labelLarge)
                        .foregroundStyle(M3Color.onSurface)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 4)

                    M3Badge(
                        text: "\(projection.runningCount)/\(projection.totalCount)",
                        tone: projection.runningCount > 0 ? .success : .neutral,
                        isMonospaced: true
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(
                projection.processes.isEmpty
                    ? (isExpanded ? "Collapse \(project.name)" : "Expand \(project.name)")
                    : "Select all \(projection.totalCount) process\(projection.totalCount == 1 ? "" : "es") in \(project.name) (Cmd/Shift-click to add or toggle)"
            )

            if isBusy {
                ProgressView()
                    .controlSize(.mini)
            } else {
                if projection.runningCount < projection.totalCount {
                    Button {
                        Task { await store.startProject(id: project.id) }
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9))
                    }
                    .m3Button(.tonal, density: .mini)
                    .help("Start All in \(project.name)")
                }
                if projection.runningCount > 0 {
                    Button {
                        Task { await store.stopProject(id: project.id) }
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 9))
                    }
                    .m3Button(.destructiveTonal, density: .mini)
                    .help("Stop All in \(project.name)")
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .background(backgroundColor)
        .overlay(
            RoundedRectangle(cornerRadius: M3Shape.extraSmall)
                .strokeBorder(borderColor, lineWidth: isDropTarget ? 1.5 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: M3Shape.extraSmall))
        .dropDestination(for: ConsoleDragPayload.self) { payloads, _ in
            handleDrop(payloads, ontoProjectID: project.id, beforeProcessID: nil)
        } isTargeted: { isTargeted in
            store.consoleDropTargetedProjectID = isTargeted ? project.id : (store.consoleDropTargetedProjectID == project.id ? nil : store.consoleDropTargetedProjectID)
        }
        .contextMenu {
            savedProjectContextMenu(projection)
        }
    }

    private func savedProcessSidebarRow(
        project: SavedProject,
        state: SavedProjectProcessRuntimeState,
        showFolderLabel: Bool
    ) -> some View {
        let proc = state.process
        let displayPort = state.livePort?.displayPort ?? proc.port.map { ":\($0)" }
        let abbreviatedDir = FolderRuntimeGroup.abbreviateHomePath(proc.workingDirectory)
        let folderName: String = {
            let trimmed = proc.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return "" }
            let last = URL(fileURLWithPath: trimmed).lastPathComponent
            return (last.isEmpty || last == "/") ? "" : last
        }()
        let isDropTarget = store.consoleDropTargetedProcessID == proc.id
        let metricsText: String? = {
            guard state.isRunning else { return nil }
            if let live = state.livePort, live.source == .hostProcess {
                return "\(live.formattedCPU) • \(live.formattedMemory)"
            }
            if let liveProc = state.liveProcess {
                return "\(liveProc.formattedCPU) • \(liveProc.formattedMemory)"
            }
            return nil
        }()
        let tooltipText = [proc.command, abbreviatedDir]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: M3Spacing.xs) {
                M3StatusDot(
                    isActive: state.isRunning,
                    activeColor: state.isDocker ? M3Color.tertiary : M3Color.success
                )

                Text(proc.name)
                    .font(M3Typography.bodyMedium.weight(.medium))
                    .foregroundStyle(M3Color.onSurface)
                    .lineLimit(1)

                if !state.isRunning {
                    M3Badge(text: "Stopped", tone: .neutral)
                }

                Spacer(minLength: 4)

                if let displayPort {
                    Text(displayPort)
                        .font(M3Typography.monoBadge.weight(.semibold))
                        .foregroundStyle(state.isRunning ? M3Color.primary : M3Color.onSurfaceVariant)
                } else if state.isRunning {
                    Text("—")
                        .font(M3Typography.monoBadge.weight(.semibold))
                        .foregroundStyle(M3Color.onSurfaceVariant)
                }
            }

            if (showFolderLabel && !folderName.isEmpty) || !proc.command.isEmpty {
                HStack(spacing: 4) {
                    if showFolderLabel && !folderName.isEmpty {
                        HStack(spacing: 3) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 9))
                            Text(folderName)
                                .font(M3Typography.labelSmall)
                                .lineLimit(1)
                        }
                        .foregroundStyle(M3Color.onSurfaceVariant)
                    }

                    if !proc.command.isEmpty {
                        Text(proc.command)
                            .font(M3Typography.monoCaption)
                            .foregroundStyle(M3Color.onSurfaceVariant)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }

            if let metricsText {
                Text(metricsText)
                    .font(M3Typography.monoCaption)
                    .foregroundStyle(M3Color.onSurfaceVariant)
            }
        }
        .padding(.vertical, 2)
        .help(tooltipText)
        .overlay(alignment: .top) {
            if isDropTarget {
                Rectangle()
                    .fill(M3Color.primary)
                    .frame(height: 2)
            }
        }
    }

    private struct FlattenedGroupContext {
        let iconName: String
        let title: String
        let branch: String?
    }

    private func relativeSubfolder(of workingDirectory: String?, inside groupFolderPath: String?) -> String? {
        guard let rawDir = workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawDir.isEmpty,
              let rawRoot = groupFolderPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawRoot.isEmpty else {
            return nil
        }
        let resolvedDir = CanonicalPath.resolve(rawDir)
        let resolvedRoot = CanonicalPath.resolve(rawRoot)
        let prefix = resolvedRoot == "/" ? "/" : resolvedRoot + "/"
        guard resolvedDir != resolvedRoot, resolvedDir.hasPrefix(prefix) else {
            return nil
        }
        let relative = String(resolvedDir.dropFirst(prefix.count))
        return relative.isEmpty ? nil : relative
    }

    private func flattenedGroupContext(for group: RuntimeGroup, workingDirectory: String? = nil) -> FlattenedGroupContext? {
        switch group.kind {
        case .project:
            let sub = relativeSubfolder(of: workingDirectory, inside: group.folder?.folderPath)
            let displayTitle = sub.map { "\(group.title)/\($0)" } ?? group.title
            return FlattenedGroupContext(
                iconName: sidebarGroupIconName(for: .project),
                title: displayTitle,
                branch: group.folder?.worktree?.branch
            )
        case .app:
            if let proc = group.processes.first,
               group.title.caseInsensitiveCompare(proc.name) == .orderedSame {
                return nil
            }
            return FlattenedGroupContext(
                iconName: sidebarGroupIconName(for: .app),
                title: group.title,
                branch: nil
            )
        case .compose:
            return nil
        }
    }

    private func expandedSubfolderContext(for group: RuntimeGroup, workingDirectory: String?) -> FlattenedGroupContext? {
        guard group.kind == .project,
              let sub = relativeSubfolder(of: workingDirectory, inside: group.folder?.folderPath) else {
            return nil
        }
        return FlattenedGroupContext(
            iconName: "folder.fill",
            title: sub,
            branch: nil
        )
    }

    @ViewBuilder
    private func sidebarGroupRows(_ group: RuntimeGroup, queryActive: Bool) -> some View {
        if group.shouldFlattenInConsoleSidebar {
            if let container = group.containers.first {
                let groupContext = flattenedGroupContext(for: group, workingDirectory: container.workingDirectory)
                let item = container.target.sidebarItem
                containerSidebarRow(container, groupContext: groupContext)
                    .tag(item)
                    .contextMenu {
                        liveItemsContextMenu(for: item)
                    }
            } else if let proc = group.processes.first {
                let groupContext = flattenedGroupContext(for: group, workingDirectory: proc.workingDirectory)
                let item = ConsoleSidebarItem.hostProcess(pid: proc.pid)
                processSidebarRow(proc, groupContext: groupContext)
                    .tag(item)
                    .draggable(dragPayload(for: item))
                    .contextMenu {
                        liveItemsContextMenu(for: item)
                    }
            }
        } else if group.consoleItemCount >= 2 {
            let itemCount = group.consoleItemCount
            let isExpanded = store.effectiveExpansion(
                for: group.id,
                kind: group.kind,
                hasMatches: itemCount > 0,
                queryActive: queryActive
            )

            selectableGroupHeader(group, itemCount: itemCount, isExpanded: isExpanded)
                .draggable(dragPayload(forGroup: group))
                .contextMenu {
                    liveItemsContextMenu(forItems: effectiveContextItems(forGroup: group))
                }

            if isExpanded {
                ForEach(group.containers) { container in
                    let item = container.target.sidebarItem
                    containerSidebarRow(
                        container,
                        groupContext: expandedSubfolderContext(for: group, workingDirectory: container.workingDirectory)
                    )
                        .padding(.leading, 14)
                        .tag(item)
                        .contextMenu {
                            liveItemsContextMenu(for: item)
                        }
                }

                ForEach(group.processes) { proc in
                    let item = ConsoleSidebarItem.hostProcess(pid: proc.pid)
                    processSidebarRow(
                        proc,
                        groupContext: expandedSubfolderContext(for: group, workingDirectory: proc.workingDirectory)
                    )
                        .padding(.leading, 14)
                        .tag(item)
                        .draggable(dragPayload(for: item))
                        .contextMenu {
                            liveItemsContextMenu(for: item)
                        }
                }
            }
        }
    }

    private func selectableGroupHeader(
        _ group: RuntimeGroup,
        itemCount: Int,
        isExpanded: Bool
    ) -> some View {
        let selectionState = store.consoleGroupSelectionState(group)
        let backgroundColor: Color = switch selectionState {
        case .all:
            M3Color.primaryContainer.opacity(0.65)
        case .partial:
            M3Color.primaryContainer.opacity(0.32)
        case .none:
            Color.clear
        }
        let borderColor: Color = switch selectionState {
        case .all:
            M3Color.primary.opacity(0.75)
        case .partial:
            M3Color.primary.opacity(0.4)
        case .none:
            Color.clear
        }

        return HStack(spacing: M3Spacing.xs) {
            Button {
                store.toggleGroup(group.id, kind: group.kind)
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(M3Color.onSurfaceVariant)
                    .frame(width: 14, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Collapse \(group.title)" : "Expand \(group.title)")

            Button {
                let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
                let additive = flags.contains(.command) || flags.contains(.shift)
                store.selectConsoleGroup(group, additive: additive)
            } label: {
                HStack(spacing: M3Spacing.xs) {
                    Image(systemName: sidebarGroupIconName(for: group.kind))
                        .font(.caption2)
                        .foregroundStyle(selectionState == .all ? M3Color.primary : M3Color.onSurfaceVariant)

                    Text(group.title)
                        .font(M3Typography.labelLarge)
                        .foregroundStyle(M3Color.onSurface)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let branch = group.folder?.worktree?.branch {
                        Text(branch)
                            .font(M3Typography.monoCaption)
                            .foregroundStyle(M3Color.onSurfaceVariant)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    M3Badge(
                        text: "\(itemCount)",
                        tone: selectionState == .all ? .primary : .neutral,
                        isMonospaced: true
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Select all \(itemCount) items in \(group.title) (Cmd/Shift-click to add or toggle)")
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .background(backgroundColor)
        .overlay(
            RoundedRectangle(cornerRadius: M3Shape.extraSmall)
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: M3Shape.extraSmall))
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

    private func containerSidebarRow(
        _ item: ConsoleSidebarContainerItem,
        groupContext: FlattenedGroupContext? = nil
    ) -> some View {
        let isIgnored = store.isIgnored(item)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: M3Spacing.xs) {
                Image(systemName: "shippingbox.fill")
                    .font(.caption)
                    .foregroundStyle(item.state.lowercased() == "running" ? M3Color.tertiary : M3Color.onSurfaceVariant)
                Text(item.serviceName)
                    .font(M3Typography.bodyMedium.weight(.medium))
                    .foregroundStyle(M3Color.onSurface)
                    .lineLimit(1)
                if isIgnored {
                    M3Badge(text: "Ignored", tone: .warning)
                }
                Spacer()
                M3Badge(text: item.state, tone: .tertiary)
            }
            HStack(spacing: M3Spacing.xs) {
                if let groupContext {
                    HStack(spacing: 4) {
                        Image(systemName: groupContext.iconName)
                            .font(.system(size: 9))
                        Text(groupContext.title)
                            .fontWeight(.medium)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let branch = groupContext.branch {
                            Text(branch)
                                .font(M3Typography.monoCaption)
                                .lineLimit(1)
                        }
                    }
                    .font(M3Typography.labelSmall)
                    .foregroundStyle(M3Color.onSurfaceVariant)
                } else {
                    Text(item.projectName)
                        .font(M3Typography.labelSmall)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                        .lineLimit(1)
                }
                if !item.publishedPorts.isEmpty {
                    Text(item.publishedPorts.map { ":\($0)" }.joined(separator: ", "))
                        .font(M3Typography.monoCaption)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                }
            }
        }
        .padding(.vertical, 2)
        .opacity(isIgnored ? 0.6 : 1.0)
    }

    private func processSidebarRow(
        _ proc: SystemProcess,
        groupContext: FlattenedGroupContext? = nil
    ) -> some View {
        let isIgnored = store.isIgnored(proc)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: M3Spacing.xs) {
                Text(proc.name)
                    .font(M3Typography.bodyMedium.weight(.medium))
                    .foregroundStyle(M3Color.onSurface)
                    .lineLimit(1)

                if proc.isSupervised {
                    M3Badge(text: "Supervised", tone: .success)
                }

                if isIgnored {
                    M3Badge(text: "Ignored", tone: .warning)
                }

                Spacer(minLength: 4)

                Text("PID \(proc.pid)")
                    .font(M3Typography.monoCaption)
                    .foregroundStyle(M3Color.onSurfaceVariant)
            }

            if let groupContext {
                HStack(spacing: 4) {
                    Image(systemName: groupContext.iconName)
                        .font(.system(size: 9))
                        .foregroundStyle(M3Color.onSurfaceVariant)
                    Text(groupContext.title)
                        .font(M3Typography.labelSmall)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let branch = groupContext.branch {
                        Text(branch)
                            .font(M3Typography.monoCaption)
                            .foregroundStyle(M3Color.onSurfaceVariant)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
            }

            HStack(spacing: M3Spacing.xs) {
                Text("\(proc.formattedCPU) • \(proc.formattedMemory)")
                    .font(M3Typography.monoCaption)
                    .foregroundStyle(M3Color.onSurfaceVariant)

                if proc.uid == 0 {
                    M3Badge(text: "root", tone: .warning)
                }

                Spacer(minLength: 4)

                if !proc.listeningPorts.isEmpty {
                    Text(proc.listeningPorts.prefix(3).map { ":\($0)" }.joined(separator: " "))
                        .font(M3Typography.monoBadge.weight(.semibold))
                        .foregroundStyle(M3Color.primary)
                }
            }
        }
        .padding(.vertical, 2)
        .opacity(isIgnored ? 0.6 : 1.0)
    }

    private func effectiveContextItems(for clickedItem: ConsoleSidebarItem) -> Set<ConsoleSidebarItem> {
        if store.selectedConsoleItems.contains(clickedItem) {
            return store.selectedConsoleItems
        }
        return [clickedItem]
    }

    private func effectiveContextItems(forGroup group: RuntimeGroup) -> Set<ConsoleSidebarItem> {
        let groupItems = Set(group.consoleSidebarItems)
        if !groupItems.isEmpty && groupItems.isSubset(of: store.selectedConsoleItems) {
            return store.selectedConsoleItems
        }
        return groupItems
    }

    private func dragPayload(for item: ConsoleSidebarItem) -> ConsoleDragPayload {
        if store.selectedConsoleItems.contains(item) {
            return ConsoleDragPayload(items: Array(store.selectedConsoleItems))
        }
        return ConsoleDragPayload(items: [item])
    }

    private func dragPayload(forGroup group: RuntimeGroup) -> ConsoleDragPayload {
        ConsoleDragPayload(items: Array(effectiveContextItems(forGroup: group)))
    }

    private func handleDrop(
        _ payloads: [ConsoleDragPayload],
        ontoProjectID targetProjectID: UUID,
        beforeProcessID: UUID?
    ) -> Bool {
        let allItems = payloads.flatMap(\.items)
        guard !allItems.isEmpty else { return false }

        var hostProcs: [SystemProcess] = []
        var sameProjectSavedIDs: [UUID] = []
        var otherProjectSavedItems: [ConsoleSidebarItem] = []

        for item in allItems {
            switch item {
            case let .hostProcess(pid):
                if let proc = store.resolveHostProcess(pid: pid) {
                    hostProcs.append(proc)
                }
            case let .savedProcess(projectID, processID):
                if projectID == targetProjectID {
                    sameProjectSavedIDs.append(processID)
                } else {
                    otherProjectSavedItems.append(item)
                }
            case .container:
                continue
            }
        }

        var didHandle = false

        if !hostProcs.isEmpty {
            store.addHostProcesses(hostProcs, toProjectID: targetProjectID)
            didHandle = true
        }

        if !otherProjectSavedItems.isEmpty {
            store.moveSavedProcesses(
                otherProjectSavedItems,
                toProjectID: targetProjectID,
                beforeProcessID: beforeProcessID
            )
            didHandle = true
        }

        if let targetProcID = beforeProcessID, !sameProjectSavedIDs.isEmpty {
            for procID in sameProjectSavedIDs where procID != targetProcID {
                store.reorderSavedProcess(
                    id: procID,
                    inProjectID: targetProjectID,
                    beforeProcessID: targetProcID
                )
                didHandle = true
            }
        }

        if didHandle {
            let groupID = RuntimeGroupID.savedProject(id: targetProjectID)
            if !store.isGroupExpanded(groupID, kind: .project) {
                store.setGroupExpanded(groupID, true)
            }
        }

        return didHandle
    }

    private func performDeleteKeyAction(on items: Set<ConsoleSidebarItem>) {
        guard !items.isEmpty else { return }
        let savedItems = items.filter { $0.savedProcessIDs != nil }
        let liveItems = items.filter { $0.savedProcessIDs == nil }
        if !savedItems.isEmpty {
            store.removeSavedProcesses(savedItems)
        }
        if !liveItems.isEmpty {
            store.ignoreConsoleItems(liveItems)
        }
    }

    @ViewBuilder
    private func savedProjectContextMenu(_ projection: SavedProjectProjection) -> some View {
        let project = projection.project
        if projection.runningCount < projection.totalCount {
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
        Button("Edit...") {
            store.activeSavedProjectDraft = SavedProjectEditorDraft(existingProject: project)
        }
        Button("Export mprocs.yaml...") {
            onExportMprocs(project)
        }
        Divider()
        Button("Delete Project", role: .destructive) {
            store.deleteSavedProject(id: project.id)
        }
    }

    @ViewBuilder
    private func savedProcessContextMenu(
        for clickedItem: ConsoleSidebarItem,
        project: SavedProject,
        state: SavedProjectProcessRuntimeState
    ) -> some View {
        let items = effectiveContextItems(for: clickedItem)
        let summary = SelectionSummary(items: items, store: store)

        if items.count == 1 {
            if state.isRunning {
                Button("Restart") {
                    Task { await store.restartSavedProcess(state.process) }
                }
                Button("Stop", role: .destructive) {
                    Task { await store.stopSavedProcess(state.process) }
                }
            } else {
                Button("Start") {
                    Task { await store.startSavedProcess(state.process) }
                }
                .disabled(state.process.command.isEmpty || state.process.workingDirectory.isEmpty)
            }
        } else {
            if !summary.stoppedSavedRefs.isEmpty {
                Button("Start") {
                    Task { await store.startSavedProcesses(summary.stoppedSavedRefs) }
                }
            }
            if !summary.runningSavedRefs.isEmpty {
                Button("Stop") {
                    Task { await store.stopSavedProcesses(summary.runningSavedRefs) }
                }
            }
        }

        if store.savedProjects.count > 1 && !summary.savedRefs.isEmpty {
            Divider()
            Menu("Move to Project") {
                ForEach(store.savedProjects.filter { $0.id != project.id || items.count > 1 }) { target in
                    Button(target.name) {
                        store.moveSavedProcesses(items, toProjectID: target.id)
                    }
                }
            }
        }

        if !summary.hostProcesses.isEmpty {
            Divider()
            Button("Create Project from Selection...") {
                store.openCreateProjectEditor(fromHostProcesses: summary.hostProcesses)
            }
            if !store.savedProjects.isEmpty {
                Menu("Add to Project") {
                    ForEach(store.savedProjects) { target in
                        Button(target.name) {
                            store.addHostProcesses(summary.hostProcesses, toProjectID: target.id)
                        }
                    }
                }
            }
        }

        if let firstDir = summary.workspaceDirectories.first {
            Divider()
            Button("Reveal in Finder") {
                store.openInFinder(folderPath: firstDir)
            }
            Button("Open in Editor") {
                store.openInIDE(workspacePath: firstDir)
            }
            Button("Open in Terminal") {
                store.openInTerminal(workspacePath: firstDir, command: nil)
            }
        }

        Divider()

        if !summary.savedRefs.isEmpty {
            Button("Remove from Project", role: .destructive) {
                store.removeSavedProcesses(items)
            }
        }

        if summary.hasIgnorableLiveItems {
            Button("Ignore") {
                store.ignoreConsoleItems(items)
            }
        }

        if summary.hasIgnoredLiveItems {
            Button("Un-ignore") {
                store.unignoreConsoleItems(items)
            }
        }

        if !summary.terminableHostPIDs.isEmpty {
            Button("Terminate", role: .destructive) {
                Task { await store.terminateHostProcesses(summary.terminableHostPIDs) }
            }
        }
    }

    @ViewBuilder
    private func liveItemsContextMenu(for clickedItem: ConsoleSidebarItem) -> some View {
        liveItemsContextMenu(forItems: effectiveContextItems(for: clickedItem))
    }

    @ViewBuilder
    private func liveItemsContextMenu(forItems items: Set<ConsoleSidebarItem>) -> some View {
        let summary = SelectionSummary(items: items, store: store)

        if !summary.hostProcesses.isEmpty {
            Button("Create Project from Selection...") {
                store.openCreateProjectEditor(fromHostProcesses: summary.hostProcesses)
            }
            if !store.savedProjects.isEmpty {
                Menu("Add to Project") {
                    ForEach(store.savedProjects) { target in
                        Button(target.name) {
                            store.addHostProcesses(summary.hostProcesses, toProjectID: target.id)
                        }
                    }
                }
            }
            Divider()
        }

        if summary.hasIgnoredLiveItems {
            Button("Un-ignore") {
                store.unignoreConsoleItems(items)
            }
        }

        if summary.hasIgnorableLiveItems {
            Button("Ignore") {
                store.ignoreConsoleItems(items)
            }
        }

        if !summary.savedRefs.isEmpty {
            Button("Remove from Project", role: .destructive) {
                store.removeSavedProcesses(items)
            }
        }

        if !summary.terminableHostPIDs.isEmpty {
            Button("Terminate", role: .destructive) {
                Task { await store.terminateHostProcesses(summary.terminableHostPIDs) }
            }
        }

        if let firstDir = summary.workspaceDirectories.first {
            Divider()
            Button("Reveal in Finder") {
                store.openInFinder(folderPath: firstDir)
            }
            Button("Open in Editor") {
                store.openInIDE(workspacePath: firstDir)
            }
            Button("Open in Terminal") {
                store.openInTerminal(workspacePath: firstDir, command: nil)
            }
        }
    }
}

// MARK: - Isolated Filter Toolbar View

private struct ConsoleFilterToolbarView: View {
    @Bindable var store: RuntimeStore

    var body: some View {
        let trimmedQuery = store.logSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchIndex = store.displayedLogIndex

        VStack(alignment: .leading, spacing: M3Spacing.xs) {
            HStack(spacing: M3Spacing.xs) {
                M3SearchField(
                    placeholder: store.logSearchMode == .filter
                        ? "Filter log messages, subsystem, category..."
                        : "Find in logs (keeps context)...",
                    text: $store.logSearchQuery
                )
                .frame(minWidth: 150)

                M3SegmentedControl(
                    options: Array(LogSearchMode.allCases),
                    selection: $store.logSearchMode,
                    title: \.displayName
                )
                .frame(width: 118)

                if !trimmedQuery.isEmpty {
                    let countLabel: String = {
                        if searchIndex.totalCount == 0 {
                            return "0 matches"
                        }
                        let clamped = ((store.activeSearchMatchIndex % searchIndex.totalCount) + searchIndex.totalCount) % searchIndex.totalCount
                        return "\(clamped + 1)/\(searchIndex.totalCount)"
                    }()

                    Text(store.isLogSearchPending ? "Searching…" : countLabel)
                        .font(M3Typography.monoCaption)
                        .foregroundStyle(searchIndex.totalCount > 0 ? M3Color.onSurface : M3Color.error)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(M3Color.surfaceContainerHigh)
                        .clipShape(RoundedRectangle(cornerRadius: M3Shape.extraSmall))
                        .fixedSize(horizontal: true, vertical: false)

                    Button {
                        store.stepDisplayedMatch(delta: -1)
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .m3Button(.icon, density: .mini)
                    .disabled(store.isLogSearchPending || searchIndex.totalCount == 0)
                    .help("Previous match")

                    Button {
                        store.stepDisplayedMatch(delta: 1)
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .m3Button(.icon, density: .mini)
                    .disabled(store.isLogSearchPending || searchIndex.totalCount == 0)
                    .help("Next match")
                }
            }

            M3FlowLayout(horizontalSpacing: M3Spacing.xs, verticalSpacing: M3Spacing.xs) {
                Picker("Source", selection: $store.logSourceFilter) {
                    Text("All Sources").tag(LogSourceFilter.all)
                    ForEach(store.logMetadata.activeSources, id: \.self) { source in
                        Text(source.displayName).tag(LogSourceFilter.specific(source))
                    }
                }
                .frame(width: 130)

                Picker("Severity", selection: $store.minimumLogSeverity) {
                    ForEach(LogSeverity.allCases, id: \.self) { sev in
                        Text(sev == .debug ? "All (Debug+)" : "\(sev.displayName)+").tag(sev)
                    }
                }
                .frame(width: 118)

                if !store.logMetadata.targets.isEmpty && store.logMetadata.targets.allSatisfy(\.stdoutOnly) {
                    Text("Stdout only")
                } else {
                    Toggle("Process only", isOn: $store.processLogsOnly)
                        .toggleStyle(.checkbox)
                        .help("Prefer process output over system logs. Node and npm always use stdout only.")
                }

                Button {
                    store.isLogTailPaused.toggle()
                } label: {
                    Label(
                        store.isLogTailPaused ? "Resume" : "Pause",
                        systemImage: store.isLogTailPaused ? "play.fill" : "pause.fill"
                    )
                }
                .m3Button(store.isLogTailPaused ? .filled : .tonal, density: .small)
                .help(store.isLogTailPaused ? "Resume auto-scrolling to latest entries" : "Pause auto-scrolling while inspecting earlier lines")

                Menu {
                    Button("Copy Selected (\(store.selectedLogEntryIDs.count))") {
                        store.copyDisplayedLogs(.selected)
                    }
                    .disabled(store.selectedLogEntryIDs.isEmpty)

                    Button("Copy Visible") {
                        store.copyDisplayedLogs(.visible)
                    }
                    .disabled(!store.hasDisplayedRows)

                    Button("Copy Last 100 Lines") {
                        store.copyDisplayedLogs(.last(100))
                    }
                    .disabled(!store.hasDisplayedRows)

                    Button("Copy Errors Only") {
                        store.copyDisplayedLogs(.errors)
                    }
                    .disabled(!store.hasDisplayedErrors)

                    Button("Copy Raw Messages") {
                        store.copyDisplayedLogs(.raw)
                    }
                    .disabled(!store.hasDisplayedRows)
                } label: {
                    M3MenuPillLabel(title: "Copy", systemImage: "doc.on.doc", variant: .outlined, density: .small)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(!store.hasDisplayedRows)

                Menu {
                    Button {
                        store.exportDisplayedLogs()
                    } label: {
                        Label("Copy for AI", systemImage: "doc.on.clipboard")
                    }
                    .disabled(!store.hasDisplayedRows && store.selectedLogTargets.isEmpty)

                    Divider()

                    if store.installedAICLIs.isEmpty {
                        Button("No AI CLI detected (claude, codex, gemini, opencode)") {}
                            .disabled(true)
                    } else {
                        ForEach(store.installedAICLIs) { agent in
                            Button {
                                store.exportDisplayedLogs(agent: agent)
                            } label: {
                                Label("Open in \(agent.cli.displayName)", systemImage: "terminal")
                            }
                        }
                    }

                    Divider()

                    Button("Refresh AI CLIs") {
                        store.refreshInstalledAICLIs()
                    }
                } label: {
                    M3MenuPillLabel(title: "AI", systemImage: "sparkles", variant: .tonal, density: .small)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Button {
                    store.clearConsoleLogs()
                    store.clearLogEntrySelection()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
                .m3Button(.outlined, density: .small)
                .disabled(!store.hasLogEntries)
            }
        }
    }
}

// MARK: - Isolated Log Stream View

func selectedLogProvider(_ snapshot: LogCopy) -> NSItemProvider {
    let provider = NSItemProvider()
    provider.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier,
                                         visibility: .all) { completion in
        completion(Data(snapshot.format(.selected).utf8), nil)
        return nil
    }
    return provider
}

private struct ConsoleLogStreamView: View {
    @Bindable var store: RuntimeStore
    @FocusState private var isLogStreamFocused: Bool
    /// True while the viewport is pinned to the newest entry. Cleared when the user scrolls away.
    @StateObject private var follow = LogFollowState()

    var body: some View {
        let entries = store.displayedLogRows
        let trimmedQuery = store.displayedLogQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchIndex = store.displayedLogIndex
        let showServiceBadge = store.logMetadata.targets.count > 1

        if LogViewport.enabled && !entries.isEmpty {
            LogViewport(store: store, entries: entries, showService: showServiceBadge,
                        query: trimmedQuery, active: searchIndex.activeLocation(at: store.activeSearchMatchIndex),
                        selection: store.selectedLogEntryIDs, expanded: store.expandedStructuredViewModes,
                        paused: store.isLogTailPaused, findToken: store.searchScrollRequestToken)
        } else {
            swiftList(entries: store.displayedLogEntries, trimmedQuery: trimmedQuery, searchIndex: searchIndex, showServiceBadge: showServiceBadge)
        }
    }

    private func swiftList(entries: [LogEntry], trimmedQuery: String, searchIndex: LogSearchIndex,
                           showServiceBadge: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                if entries.isEmpty {
                    VStack(alignment: .leading, spacing: M3Spacing.xs) {
                        Text(!store.hasLogEntries
                             ? "Waiting for log entries..."
                             : "No log entries match the current filters.")
                            .font(M3Typography.monoBody)
                            .foregroundStyle(M3Color.onSurfaceVariant)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(M3Spacing.lg)
                } else {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(entries) { entry in
                            let isSelected = store.selectedLogEntryIDs.contains(entry.sequence)
                            let isExpanded = store.expandedStructuredLogEntryIDs.contains(entry.sequence)
                            let expandedMode = store.expandedStructuredViewModes[entry.sequence] ?? .primary
                            let activeMessageMatch = trimmedQuery.isEmpty ? nil : searchIndex.activeMatchIndexInSegment(
                                for: entry.sequence,
                                isStructuredBlock: false,
                                activeIndex: store.activeSearchMatchIndex
                            )
                            let activeStructuredMatch = (trimmedQuery.isEmpty || !isExpanded) ? nil : searchIndex.activeMatchIndexInSegment(
                                for: entry.sequence,
                                isStructuredBlock: true,
                                activeIndex: store.activeSearchMatchIndex
                            )

                            ConsoleLogRowView(
                                entry: entry,
                                showServiceBadge: showServiceBadge,
                                isSelected: isSelected,
                                isExpanded: isExpanded,
                                expandedMode: expandedMode,
                                searchQuery: trimmedQuery.isEmpty ? "" : store.displayedLogQuery,
                                activeMessageMatch: activeMessageMatch,
                                activeStructuredMatch: activeStructuredMatch,
                                store: store,
                                onSelect: {
                                    let flags = NSEvent.modifierFlags
                                    isLogStreamFocused = true
                                    store.selectLogEntry(
                                        entry.sequence,
                                        isCommandPressed: flags.contains(.command),
                                        isShiftPressed: flags.contains(.shift)
                                    )
                                }
                            )
                            .equatable()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(M3Spacing.md)
                }
            }
            .background(M3Color.surfaceContainerLowest)
            .focusable()
            .focused($isLogStreamFocused)
            .onCopyCommand {
                guard !store.selectedLogEntryIDs.isEmpty else { return [] }
                let snapshot = store.freezeDisplayedLogs()
                let provider = selectedLogProvider(snapshot)
                return [provider]
            }
            .trackScrollBottom(follow: follow, paused: store.isLogTailPaused) { atBottom, contentChanged in
                if atBottom {
                    if !follow.isFollowingTail { follow.isFollowingTail = true }
                    if follow.unseenLogCount != 0 { follow.unseenLogCount = 0 }
                } else if (follow.userScrolling || !contentChanged && NSApp.currentEvent?.type == .scrollWheel) && follow.isFollowingTail {
                    // Content unchanged but offset moved away from bottom: the user scrolled.
                    follow.isFollowingTail = false
                }
            }
            .onChange(of: store.isLogTailPaused) { paused, nowPaused in
                guard paused, !nowPaused, let last = entries.last?.sequence else { return }
                follow.isFollowingTail = true
                follow.unseenLogCount = 0
                follow.lastSeenSequence = last
                proxy.scrollTo(last, anchor: .bottom)
            }
            .task(id: entries.last?.sequence) { @MainActor in
                guard let lastSequence = entries.last?.sequence else { return }
                // Resolve the new last ID after the lazy stack has applied a rolling replacement.
                await Task.yield()
                guard !Task.isCancelled else { return }
                if follow.isFollowingTail && !store.isLogTailPaused {
                    proxy.scrollTo(lastSequence, anchor: .bottom)
                } else {
                    let added = entries.reversed().prefix { $0.sequence > (follow.lastSeenSequence ?? lastSequence) }.count
                    follow.unseenLogCount = max(added, 1)
                }
            }
            .onChange(of: entries.last?.sequence, initial: true) { _, seq in
                // Track the newest sequence acknowledged by the viewport.
                if follow.isFollowingTail && !store.isLogTailPaused { follow.lastSeenSequence = seq }
            }
            .overlay(alignment: .bottomTrailing) {
                if !follow.isFollowingTail, let last = entries.last?.sequence {
                    Button {
                        follow.isFollowingTail = true
                        follow.unseenLogCount = 0
                        follow.lastSeenSequence = last
                        store.isLogTailPaused = false
                        proxy.scrollTo(last, anchor: .bottom)
                    } label: {
                        Label(
                            follow.unseenLogCount > 0 ? "\(follow.unseenLogCount) new • Latest" : "Jump to latest",
                            systemImage: "arrow.down.to.line"
                        )
                    }
                    .m3Button(.filled, density: .small)
                    .padding(M3Spacing.md)
                    .transition(.opacity)
                }
            }
            .onChange(of: store.searchScrollRequestToken) { _, _ in
                guard let targetSeq = store.searchScrollTargetSequence else { return }
                follow.isFollowingTail = false
                withAnimation(.easeInOut(duration: 0.15)) {
                    proxy.scrollTo(targetSeq, anchor: .center)
                }
            }
        }
    }
}

// MARK: - Follow state (plain ObservableObject; avoids the @State macro dependency)

@MainActor
private final class LogFollowState: ObservableObject {
    @Published var isFollowingTail = true
    @Published var unseenLogCount = 0
    var userScrolling = false
    var lastSeenSequence: UInt64?
}

// MARK: - Scroll bottom tracking

private struct ScrollBottomState: Equatable {
    var atBottom: Bool
    var contentHeight: CGFloat
    #if CONSOLE_BENCHMARK
    var offset: CGFloat = 0
    #endif
}

private extension View {
    /// Reports whether the scroll view is at its bottom edge (macOS 15+; no-op on older systems).
    @ViewBuilder
    func trackScrollBottom(follow: LogFollowState, paused: Bool, _ handler: @escaping (_ atBottom: Bool, _ contentChanged: Bool) -> Void) -> some View {
        if #available(macOS 15.0, *) {
            self.defaultScrollAnchor(follow.isFollowingTail && !paused ? .bottom : nil, for: .sizeChanges)
                .onScrollPhaseChange { _, phase in
                    follow.userScrolling = phase == .interacting || phase == .decelerating
                }
                .onScrollGeometryChange(for: ScrollBottomState.self) { geo in
                let maxOffset = geo.contentSize.height - geo.containerSize.height
                var state = ScrollBottomState(
                    atBottom: geo.contentOffset.y >= maxOffset - 24,
                    contentHeight: geo.contentSize.height
                )
                #if CONSOLE_BENCHMARK
                state.offset = geo.contentOffset.y
                #endif
                return state
            } action: { old, new in
                #if CONSOLE_BENCHMARK
                ConsoleBenchmark.offset = new.offset
                #endif
                handler(new.atBottom, old.contentHeight != new.contentHeight)
            }
        } else {
            self
        }
    }
}

// MARK: - Equatable Log Row View

struct ConsoleLogRowView: View, Equatable {
    let entry: LogEntry
    let showServiceBadge: Bool
    let isSelected: Bool
    let isExpanded: Bool
    let expandedMode: StructuredLogExpandedMode
    private final class Prepared: ObservableObject {
        @Published var decoration: LogDecoration?
        @Published var highlights: (Token, AttributedString?, AttributedString?)?
    }
    @StateObject private var prepared = Prepared()
    private var decoration: LogDecoration? { prepared.decoration }
    private var current: LogDecoration? { decoration?.sequence == entry.sequence ? decoration : nil }
    private var badgeInfo: StructuredLogBadgeInfo? { current?.badge }
    private struct Token: Hashable {
        let id: UInt64
        let expanded: Bool
        let mode: StructuredLogExpandedMode
        let query: String
        let active: Int?
        let structured: Int?
    }
    private var token: Token {
        Token(id: entry.sequence, expanded: isExpanded, mode: expandedMode, query: searchQuery,
              active: activeMessageMatch, structured: activeStructuredMatch)
    }
    private var highlights: (Token, AttributedString?, AttributedString?)? { prepared.highlights }
    let searchQuery: String
    let activeMessageMatch: Int?
    let activeStructuredMatch: Int?
    let store: RuntimeStore
    let onSelect: () -> Void

    nonisolated static func == (lhs: ConsoleLogRowView, rhs: ConsoleLogRowView) -> Bool {
        // Published entries are immutable and sequences span target changes.
        lhs.entry.sequence == rhs.entry.sequence
            && lhs.showServiceBadge == rhs.showServiceBadge
            && lhs.isSelected == rhs.isSelected
            && lhs.isExpanded == rhs.isExpanded
            && lhs.expandedMode == rhs.expandedMode
            && lhs.searchQuery == rhs.searchQuery
            && lhs.activeMessageMatch == rhs.activeMessageMatch
            && lhs.activeStructuredMatch == rhs.activeStructuredMatch
    }

    private func copyStructured(_ extract: @escaping @Sendable (LogDecoration) -> String?) {
        let cache = store.logDecorations
        store.copyPrepared { [entry] in
            guard let result = try? await cache.prepare(entry, expanded: true) else { return nil }
            return extract(result)
        }
    }

    var body: some View {
        #if CONSOLE_BENCHMARK
        ConsoleBenchmark.configured += 1
        #endif
        let sourceStyle = consoleSourceTone(entry.source)
        let baseMessageColor = entry.severity >= .error ? consoleSeverityColor(entry.severity) : M3Color.onSurface

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: M3Spacing.sm) {
                Text(entry.formattedTimestamp)
                    .font(M3Typography.monoCaption)
                    .foregroundStyle(M3Color.onSurfaceVariant)
                    .fixedSize(horizontal: true, vertical: false)

                if showServiceBadge, let serviceLabel = entry.serviceLabel {
                    let svcColor = consoleServiceToneColor(for: entry.serviceColorIndex ?? 0)
                    Text("[\(serviceLabel)]")
                        .font(M3Typography.monoBadge.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(svcColor.opacity(0.16))
                        .foregroundStyle(svcColor)
                        .clipShape(RoundedRectangle(cornerRadius: M3Shape.extraSmall))
                        .fixedSize(horizontal: true, vertical: false)
                }

                Text(entry.source.shortBadgeLabel)
                    .font(M3Typography.monoBadge)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(sourceStyle.container)
                    .foregroundStyle(sourceStyle.onContainer)
                    .clipShape(RoundedRectangle(cornerRadius: M3Shape.extraSmall))
                    .fixedSize(horizontal: true, vertical: false)

                Text(entry.severity.displayName)
                    .font(M3Typography.monoBadge.weight(.semibold))
                    .frame(width: 48, alignment: .leading)
                    .foregroundStyle(consoleSeverityColor(entry.severity))

                if let subsystem = entry.subsystem {
                    let meta = entry.category.map { "\(subsystem):\($0)" } ?? subsystem
                    Text("[\(meta)]")
                        .font(M3Typography.monoCaption)
                        .foregroundStyle(M3Color.onSurfaceVariant)
                        .fixedSize(horizontal: true, vertical: false)
                }

                if let badgeInfo {
                    let primaryActive = isExpanded && expandedMode != .embeddedSQL
                    Button {
                        store.openOrToggleStructuredLogEntry(entry.sequence, mode: .primary)
                    } label: {
                        HStack(spacing: 3) {
                            Text(badgeInfo.primaryKind.pillLabel)
                            Image(systemName: primaryActive ? "chevron.down" : "chevron.right")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .font(M3Typography.monoBadge.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(
                            primaryActive
                                ? M3Color.primary.opacity(0.22)
                                : M3Color.surfaceContainerHigh
                        )
                        .foregroundStyle(badgeInfo.primaryKind == .json ? M3Color.primary : M3Color.tertiary)
                        .clipShape(RoundedRectangle(cornerRadius: M3Shape.extraSmall))
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                    .help(primaryActive ? "Collapse formatted \(badgeInfo.primaryKind.pillLabel)" : "Expand formatted \(badgeInfo.primaryKind.pillLabel)")

                    if badgeInfo.hasEmbeddedSQL {
                        let sqlActive = isExpanded && expandedMode == .embeddedSQL
                        Button {
                            store.openOrToggleStructuredLogEntry(entry.sequence, mode: .embeddedSQL)
                        } label: {
                            HStack(spacing: 3) {
                                Text("SQL")
                                Image(systemName: sqlActive ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            .font(M3Typography.monoBadge.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(
                                sqlActive
                                    ? M3Color.tertiary.opacity(0.22)
                                    : M3Color.surfaceContainerHigh
                            )
                            .foregroundStyle(M3Color.tertiary)
                            .clipShape(RoundedRectangle(cornerRadius: M3Shape.extraSmall))
                        }
                        .buttonStyle(.plain)
                        .fixedSize(horizontal: true, vertical: false)
                        .help(sqlActive ? "Collapse embedded SQL" : "Expand formatted SQL from log string")
                    }
                }

                if searchQuery.isEmpty {
                    Text(entry.message.isEmpty ? " " : entry.message)
                        .font(M3Typography.monoBody)
                        .foregroundStyle(baseMessageColor)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text((highlights?.0 == token ? highlights?.1 : nil) ?? AttributedString(entry.message))
                    .foregroundStyle(baseMessageColor)
                    .font(M3Typography.monoBody)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isExpanded, let parsed = current?.parsed {
                ConsoleExpandedStructuredBlockView(
                    entry: entry,
                    parsed: parsed,
                    nested: current?.nested,
                    highlighted: highlights?.0 == token ? highlights?.2 : nil,
                    expandedMode: expandedMode,
                    searchQuery: searchQuery,
                    activeStructuredMatch: activeStructuredMatch,
                    store: store
                )
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            isSelected
                ? M3Color.primaryContainer.opacity(0.45)
                : Color.clear
        )
        .clipShape(RoundedRectangle(cornerRadius: M3Shape.extraSmall))
        .overlay(
            RoundedRectangle(cornerRadius: M3Shape.extraSmall)
                .strokeBorder(isSelected ? M3Color.primary.opacity(0.5) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .simultaneousGesture(
            TapGesture().onEnded {
                onSelect()
            }
        )
        .task(id: token) {
            let key = token
            guard let result = try? await store.logDecorations.prepare(entry, expanded: isExpanded),
                  !Task.isCancelled else { return }
            if result.badge != nil { prepared.decoration = result }
            guard !key.query.isEmpty || key.expanded else { return }
            let worker = Task.detached(priority: .userInitiated) { [entry] in
                let message = key.query.isEmpty ? nil : LogSearchHighlighter.highlightedString(
                    entry.message, query: key.query, activeMatchIndex: key.active)
                var block: AttributedString?
                if key.expanded, let parsed = result.parsed, !Task.isCancelled {
                    var tokens = parsed.tokens
                    if key.mode == .embeddedSQL { tokens = parsed.embeddedSQLFields.first?.tokens ?? tokens }
                    if key.mode == .expandedNestedJSON { tokens = result.nested?.tokens ?? tokens }
                    block = LogSearchHighlighter.highlightedStructuredString(tokens: tokens, query: key.query,
                        activeMatchIndex: key.structured, colorForToken: consoleStructuredTokenColor)
                }
                return (message, block)
            }
            let colors = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            if !Task.isCancelled { prepared.highlights = (key, colors.0, colors.1) }
        }
        .contextMenu {
            Button("Copy Message") {
                copyStringToPasteboard(entry.message)
            }

            Button("Copy Full Line") {
                copyStringToPasteboard(store.formattedSingleLogLine(entry))
            }

            if let badgeInfo {
                Divider()
                let kindName = badgeInfo.primaryKind == .json ? "JSON" : "SQL"
                Button("Copy Formatted \(kindName)") { copyStructured { $0.parsed?.formattedPayload } }
                Button("Copy Raw \(kindName)") { copyStructured { $0.parsed?.rawPayload } }
                if badgeInfo.hasEmbeddedSQL {
                    Button("Copy Formatted SQL") { copyStructured { $0.parsed?.embeddedSQLFields.first?.formattedPayload } }
                }
                if badgeInfo.hasEmbeddedJSON {
                    Button("Copy JSON (Formatted Strings)") { copyStructured { $0.nested?.formatted } }
                }
            }

            if !store.selectedLogEntryIDs.isEmpty {
                Divider()
                Button("Copy Selected (\(store.selectedLogEntryIDs.count))") {
                    store.copyDisplayedLogs(.selected)
                }
            }

            Divider()

            Menu("Send to AI...") {
                let overrideSeq: UInt64? = store.selectedLogEntryIDs.contains(entry.sequence) ? nil : entry.sequence
                Button("Copy for AI") {
                    store.exportDisplayedLogs(entrySequenceOverride: overrideSeq)
                }

                Divider()

                if store.installedAICLIs.isEmpty {
                    Button("No AI CLI detected") {}
                        .disabled(true)
                } else {
                    ForEach(store.installedAICLIs) { agent in
                        Button("Open in \(agent.cli.displayName)") {
                            store.exportDisplayedLogs(agent: agent, entrySequenceOverride: overrideSeq)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Expanded Structured Block View

private struct ConsoleExpandedStructuredBlockView: View {
    let entry: LogEntry
    let parsed: ParsedStructuredLogContent
    let nested: (formatted: String, tokens: [StructuredToken])?
    let highlighted: AttributedString?
    let expandedMode: StructuredLogExpandedMode
    let searchQuery: String
    let activeStructuredMatch: Int?
    let store: RuntimeStore

    private var activeSQLField: EmbeddedStructuredField? {
        guard expandedMode == .embeddedSQL else { return nil }
        return parsed.embeddedSQLFields.first
    }

    private var activeNestedJSON: (formatted: String, tokens: [StructuredToken])? {
        guard expandedMode == .expandedNestedJSON else { return nil }
        return nested
    }

    private var activeTokens: [StructuredToken] {
        if let sqlField = activeSQLField {
            return sqlField.tokens
        }
        if let nested = activeNestedJSON {
            return nested.tokens
        }
        return parsed.tokens
    }

    private var activeFormattedPayload: String {
        if let sqlField = activeSQLField {
            return sqlField.formattedPayload
        }
        if let nested = activeNestedJSON {
            return nested.formatted
        }
        return parsed.formattedPayload
    }

    private var activeRawPayload: String {
        if let sqlField = activeSQLField {
            return sqlField.rawPayload
        }
        return parsed.rawPayload
    }

    private var headerTitle: String {
        if let sqlField = activeSQLField {
            return "Formatted SQL (\(sqlField.keyPath))"
        }
        if activeNestedJSON != nil {
            return "Formatted JSON (Nested Strings Expanded)"
        }
        return parsed.kind == .json ? "Formatted JSON" : "Formatted SQL"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            M3FlowLayout(horizontalSpacing: M3Spacing.xs, verticalSpacing: M3Spacing.xs) {
                Text(headerTitle)
                    .font(M3Typography.labelSmall)
                    .foregroundStyle(M3Color.onSurfaceVariant)

                if parsed.hasEmbeddedSQL {
                    Button {
                        store.openOrToggleStructuredLogEntry(entry.sequence, mode: .primary)
                    } label: {
                        Text("JSON")
                    }
                    .m3Button(expandedMode != .embeddedSQL ? .tonal : .outlined, density: .mini)

                    Button {
                        store.openOrToggleStructuredLogEntry(entry.sequence, mode: .embeddedSQL)
                    } label: {
                        Text("SQL")
                    }
                    .m3Button(expandedMode == .embeddedSQL ? .tonal : .outlined, density: .mini)
                }

                if parsed.kind == .json && parsed.hasEmbeddedJSON && expandedMode != .embeddedSQL {
                    Button {
                        store.toggleNestedJSONFormatting(for: entry.sequence)
                    } label: {
                        Label(
                            expandedMode == .expandedNestedJSON ? "Raw JSON Strings" : "Format JSON in strings",
                            systemImage: "curlybraces"
                        )
                    }
                    .m3Button(expandedMode == .expandedNestedJSON ? .filled : .tonal, density: .mini)
                }

                Button("Copy Formatted") {
                    copyStringToPasteboard(activeFormattedPayload)
                }
                .m3Button(.outlined, density: .mini)

                Button("Copy Raw") {
                    copyStringToPasteboard(activeRawPayload)
                }
                .m3Button(.outlined, density: .mini)

                Button {
                    store.toggleExpandedStructuredLogEntry(entry.sequence)
                } label: {
                    Image(systemName: "xmark")
                }
                .m3Button(.icon, density: .mini)
                .help("Collapse")
            }

            ScrollView([.vertical, .horizontal]) {
                Text(highlighted ?? AttributedString(activeFormattedPayload))
                    .font(M3Typography.monoBody)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(M3Spacing.sm)
            }
            .frame(maxHeight: 240)
            .background(M3Color.surfaceContainerLow)
            .clipShape(RoundedRectangle(cornerRadius: M3Shape.extraSmall))
            .overlay(
                RoundedRectangle(cornerRadius: M3Shape.extraSmall)
                    .strokeBorder(M3Color.outlineVariant.opacity(0.6), lineWidth: 1)
            )
        }
        .padding(.leading, 72)
        .padding(.vertical, 4)
    }
}
