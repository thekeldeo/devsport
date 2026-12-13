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

    private var detailView: some View {
        let showingNotes = store.consoleDetailTab == .notes
        let noteCount = store.logNotes.count
        return VStack(spacing: 0) {
            HStack {
                Picker("Console detail", selection: $store.consoleDetailTab) {
                    Text(ConsoleDetailTab.logs.displayName).tag(ConsoleDetailTab.logs)
                    Text(noteCount == 0 ? ConsoleDetailTab.notes.displayName : "Notes (\(noteCount))")
                        .accessibilityLabel(noteCount == 0 ? "Notes" : "Notes, \(noteCount) saved")
                        .tag(ConsoleDetailTab.notes)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()
            ZStack {
                // Keep the native viewport mounted so its paused scroll position survives tab switches.
                logDetail
                    .opacity(showingNotes ? 0 : 1)
                    .allowsHitTesting(!showingNotes)
                    .accessibilityHidden(showingNotes)
                    .disabled(showingNotes)

                if showingNotes {
                    ConsoleLogNotesView(store: store)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var logDetail: some View {
        if store.selectedConsoleItems.count >= 2 {
            multiSelectionDetailView(items: store.selectedConsoleItems)
        } else if let target = store.selectedConsoleTarget {
            VStack(alignment: .leading, spacing: 0) {
                targetMetadataHeader(target)
                    .padding(12)

                Divider()

                if let ttyPath = store.logMetadata.attachedTTYPath {
                    externalTTYBanner(ttyPath: ttyPath)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                }

                if !store.logMetadata.statusMessages.isEmpty {
                    statusMessagesBanner
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                }

                if let aiStatus = store.aiExportStatusMessage {
                    aiExportStatusBanner(aiStatus)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                }

                ConsoleFilterToolbarView(store: store)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                Divider()

                ConsoleLogStreamView(store: store)
            }
        } else if let selectedSaved = store.selectedSavedProcessState {
            stoppedSavedProcessDetailView(
                project: selectedSaved.project,
                state: selectedSaved.state
            )
        } else {
            ContentUnavailableView(
                "Select a Process or Container",
                systemImage: "terminal",
                description: Text("Choose a Saved Project process, running macOS process, or Docker container in the sidebar to inspect logs and manage projects.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func stoppedSavedProcessDetailView(
        project: SavedProject,
        state: SavedProjectProcessRuntimeState
    ) -> some View {
        let proc = state.process
        let displayState = store.displayState(forSavedProcess: state)
        let isBusy = store.busySavedProcessIDs.contains(proc.id)
        let retainedLines = state.supervisedProcess?.logLines ?? []
        let canStart = !proc.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !proc.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                WrappingLayout(horizontalSpacing: 8, verticalSpacing: 6) {
                    HStack(spacing: 6) {
                        ProcessIconView(
                            command: proc.command,
                            processName: proc.name,
                            executablePath: state.liveProcess?.executablePath ?? state.livePort?.executablePath,
                            isDocker: state.isDocker,
                            size: 20,
                            isDimmed: !state.isRunning && !displayState.isTransitioning
                        )
                        Text(proc.name)
                            .font(.title3.bold())
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Text(project.name)
                        .font(.caption)
                        .foregroundStyle(.primary)
                    if displayState.isTransitioning {
                        RuntimeStatus(state: displayState, showTransitionLabel: true)
                    } else if let sup = state.supervisedProcess {
                        let exitSuffix = sup.exitCode.map { " (\($0))" } ?? ""
                        Text("\(sup.state.rawValue.capitalized)\(exitSuffix)")
                            .font(.caption)
                            .foregroundStyle(sup.state == .failed ? Color.red : Color.secondary)
                    } else {
                        Text("Stopped")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let port = proc.port {
                        Text(":\(String(port))")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    if !displayState.isTransitioning {
                        if isBusy {
                            RuntimeStatus(state: .starting, showTransitionLabel: true)
                        } else {
                            Button("Start") {
                                Task { await store.startSavedProcess(proc) }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(!canStart)
                            .pointingHandOnHover(canStart)
                        }
                    }

                    Button("Edit Process...") {
                        store.openEditSavedProcess(projectID: project.id, processID: proc.id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .pointingHandOnHover()

                    Button("Edit Project...") {
                        store.openEditProject(id: project.id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .pointingHandOnHover()

                    Menu("Project Actions") {
                        savedProjectFileActions(
                            export: { exportMprocsYAML(for: project) },
                            delete: { store.deleteSavedProject(id: project.id) }
                        )
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.small)
                    .pointingHandOnHover()

                    Button("Remove from Project") {
                        store.removeSavedProcesses([.savedProcess(projectID: project.id, processID: proc.id)])
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(.red)
                    .pointingHandOnHover()
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("cmd:")
                            .font(.callout.monospaced().weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(proc.command.isEmpty ? "(none)" : proc.command)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                    }

                    WrappingLayout {
                        Text("cwd: \(proc.workingDirectory.isEmpty ? "(none)" : proc.workingDirectory)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if !proc.workingDirectory.isEmpty {
                            Button("Finder") {
                                store.openInFinder(folderPath: proc.workingDirectory)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .pointingHandOnHover()

                            Button("Editor") {
                                store.openInIDE(workspacePath: proc.workingDirectory)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .pointingHandOnHover()

                            Button("Terminal") {
                                store.openInTerminal(workspacePath: proc.workingDirectory, command: nil)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .pointingHandOnHover()
                        }
                    }
                }
            }
            .padding(12)

            Divider()

            if retainedLines.isEmpty {
                ContentUnavailableView(
                    "Process Stopped",
                    systemImage: "play.circle",
                    description: Text("Click Start to launch this process under Porthole supervision and stream its output here.")
                )
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        RuntimeSectionHeader("Retained Supervised Logs", count: retainedLines.count)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    Divider()

                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(retainedLines.enumerated()), id: \.offset) { _, line in
                                Text(line.isEmpty ? " " : line)
                                    .font(.callout.monospaced())
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(12)
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                }
            }
        }
    }

    private func multiSelectionDetailView(items: Set<ConsoleSidebarItem>) -> some View {
        let summary = SelectionSummary(items: items, store: store)
        let logTargets = store.selectedLogTargets

        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                WrappingLayout(horizontalSpacing: 8, verticalSpacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "checklist")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                        Text("\(items.count) Items Selected")
                            .font(.headline)
                            .lineLimit(1)
                    }

                    if !summary.savedEntries.isEmpty {
                        Text("\(summary.savedEntries.count) saved")
                            .font(.caption)
                            .foregroundStyle(.primary)
                    }
                    if !summary.hostProcesses.isEmpty {
                        Text("\(summary.hostProcesses.count) live")
                            .font(.caption)
                            .foregroundStyle(Color.green)
                    }
                    if !summary.containers.isEmpty {
                        Text("\(summary.containers.count) container\(summary.containers.count == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(Color.teal)
                    }
                }

                WrappingLayout {
                    if !summary.stoppedSavedRefs.isEmpty {
                        Button("Start") {
                            Task { await store.startSavedProcesses(summary.stoppedSavedRefs) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        .pointingHandOnHover()
                    }
                    if !summary.runningSavedRefs.isEmpty {
                        Button("Stop") {
                            Task { await store.stopSavedProcesses(summary.runningSavedRefs) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .pointingHandOnHover()
                    }
                    if !summary.terminableHostPIDs.isEmpty {
                        Button("Terminate") {
                            Task { await store.terminateHostProcesses(summary.terminableHostPIDs) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .tint(.red)
                        .pointingHandOnHover()
                    }
                    if !summary.hostProcesses.isEmpty {
                        Button {
                            store.openCreateProjectEditor(fromHostProcesses: summary.hostProcesses)
                        } label: {
                            Label("Save Project...", systemImage: "folder.badge.plus")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .pointingHandOnHover()

                        if !store.savedProjects.isEmpty {
                            Menu {
                                ForEach(store.savedProjects) { project in
                                    Button(project.name) {
                                        store.addHostProcesses(summary.hostProcesses, toProjectID: project.id)
                                    }
                                }
                            } label: {
                                Text("Add to Project")
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .pointingHandOnHover()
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
                                Text("Move")
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .pointingHandOnHover()
                        }
                        Button("Remove") {
                            store.removeSavedProcesses(items)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .tint(.red)
                        .pointingHandOnHover()
                    }
                    if summary.hasIgnorableLiveItems {
                        Button("Ignore") {
                            store.ignoreConsoleItems(items)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .pointingHandOnHover()
                    }
                    if summary.hasIgnoredLiveItems {
                        Button("Un-ignore") {
                            store.unignoreConsoleItems(items)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .pointingHandOnHover()
                    }
                }

                if !logTargets.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(logTargets) { descriptor in
                                serviceMuteButton(descriptor)
                            }
                        }
                    }
                }
            }
            .padding(12)

            Divider()

            if !store.logMetadata.statusMessages.isEmpty {
                statusMessagesBanner
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }

            if let aiStatus = store.aiExportStatusMessage {
                aiExportStatusBanner(aiStatus)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }

            ConsoleFilterToolbarView(store: store)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

            Divider()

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

    private func serviceMuteButton(_ descriptor: ProcessLogTargetDescriptor) -> some View {
        let isMuted = store.isLogTargetMuted(descriptor.targetID)
        let color = serviceToneColor(for: descriptor.colorIndex)
        return Button {
            store.toggleMutedLogTarget(descriptor.targetID)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(isMuted ? Color.secondary : color)
                    .frame(width: 7, height: 7)
                Text(descriptor.serviceLabel)
                    .font(.callout)
                    .strikethrough(isMuted)
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 9))
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .pointingHandOnHover()
        .help(isMuted ? "Unmute \(descriptor.serviceLabel) logs" : "Mute \(descriptor.serviceLabel) logs")
    }

    @ViewBuilder
    private func targetMetadataHeader(_ target: ConsoleTarget) -> some View {
        switch target {
        case let .hostProcess(pid):
            let proc = store.selectedConsoleProcess
            let hostDisplayState = proc.map { store.displayState(forHostProcess: $0) } ?? .running
            VStack(alignment: .leading, spacing: 6) {
                WrappingLayout(horizontalSpacing: 8, verticalSpacing: 6) {
                    HStack(spacing: 6) {
                        ProcessIconView(
                            command: store.resolvedCommandForSelectedProcess ?? proc?.commandLine,
                            processName: proc?.name,
                            executablePath: proc?.executablePath,
                            size: 20
                        )
                        Text(proc?.name ?? "Process \(pid)")
                            .font(.title3.bold())
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Text("PID \(String(pid))")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    if let proc {
                        Text(proc.ownerLabel())
                            .font(.caption)
                            .foregroundStyle(proc.uid == 0 ? Color.orange : Color.primary)
                        Text("\(proc.formattedCPU) • \(proc.formattedMemory)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        ForEach(Array(proc.listeningPorts.prefix(4)), id: \.self) { port in
                            Text(":\(String(port))")
                                .font(.caption.monospaced())
                                .foregroundStyle(Color.green)
                        }
                    }

                    if hostDisplayState.isTransitioning {
                        RuntimeStatus(state: hostDisplayState, showTransitionLabel: true)
                    } else {
                        if store.relaunchCandidateForSelectedProcess != nil {
                            Button("Relaunch Supervised") {
                                Task { await store.relaunchSelectedProcessSupervised() }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .pointingHandOnHover()
                        }

                        if let proc, proc.uid == getuid() || getuid() == 0 {
                            Button("Terminate") {
                                Task { await store.terminateSelectedProcess() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(.red)
                            .pointingHandOnHover()
                        }
                    }
                }

                if let commandOrPath = store.resolvedCommandForSelectedProcess {
                    Text(commandOrPath)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }

                WrappingLayout {
                    if let cwd = proc?.workingDirectory, !cwd.isEmpty {
                        Text("cwd: \(cwd)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Button("Finder") {
                            store.openInFinder(folderPath: cwd)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .pointingHandOnHover()

                        Button("Editor") {
                            store.openInIDE(workspacePath: cwd)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .pointingHandOnHover()

                        Button("Terminal") {
                            store.openInTerminal(workspacePath: cwd, command: nil)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .pointingHandOnHover()
                    }

                    activeSourceBadges
                }
            }

        case let .container(containerID, projectName, serviceName):
            let container = store.selectedConsoleContainer
            VStack(alignment: .leading, spacing: 6) {
                WrappingLayout(horizontalSpacing: 8, verticalSpacing: 6) {
                    HStack(spacing: 6) {
                        ProcessIconView(
                            processName: container?.imageName,
                            composeServiceName: serviceName,
                            isDocker: true,
                            size: 20
                        )
                        Text("\(projectName) / \(serviceName)")
                            .font(.title3.bold())
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Text(String(containerID.prefix(12)))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    if let container {
                        Text(container.state)
                            .font(.caption)
                            .foregroundStyle(container.state.lowercased() == "running" ? Color.green : Color.secondary)
                        ForEach(Array(container.publishedPorts.prefix(4)), id: \.self) { port in
                            Text(":\(String(port))")
                                .font(.caption.monospaced())
                                .foregroundStyle(Color.teal)
                        }
                    }

                    activeSourceBadges
                }

                if let cwd = container?.workingDirectory, !cwd.isEmpty {
                    Text("cwd: \(cwd)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    private var activeSourceBadges: some View {
        HStack(spacing: 4) {
            ForEach(store.logMetadata.activeSources, id: \.self) { source in
                Text(source.displayName)
                    .font(.caption)
                    .foregroundStyle(sourceTone(source))
            }
            if let inspection = store.logMetadata.streamInspection {
                Text("FD1: \(inspection.stdout.displayDescription)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func externalTTYBanner(ttyPath: String) -> some View {
        let detail = store.logMetadata.targets.first?.stdoutOnly == true
            ? "Relaunch Supervised to capture stdout."
            : store.processLogsOnly
            ? "System com.apple.* logs are filtered. Relaunch Supervised to capture full stdout/stderr."
            : "Unified Logs continue streaming below."
        return RuntimeNotice(
            color: .orange,
            systemImage: "info.circle.fill",
            message: "Process output is attached to external terminal \(ttyPath). \(detail)",
            trailingAction: {
                if store.relaunchCandidateForSelectedProcess != nil {
                    Button("Relaunch Supervised") {
                        Task { await store.relaunchSelectedProcessSupervised() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .pointingHandOnHover()
                }
            }
        )
    }

    private var statusMessagesBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(store.logMetadata.statusMessages, id: \.self) { msg in
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(msg)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer()
                }
            }
        }
    }

    private func aiExportStatusBanner(_ message: String) -> some View {
        RuntimeNotice(
            color: .accentColor,
            systemImage: "sparkles",
            message: message,
            trailingAction: {
                Button {
                    store.aiExportStatusMessage = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
                .pointingHandOnHover()
                .accessibilityLabel("Dismiss")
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

    private func sourceTone(_ source: LogSourceKind) -> Color {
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

@ViewBuilder
private func savedProjectFileActions(
    export: @escaping () -> Void,
    delete: @escaping () -> Void
) -> some View {
    Button("Export mprocs.yaml...", action: export)
    Divider()
    Button("Delete Project", role: .destructive, action: delete)
}

func copyStringToPasteboard(_ text: String) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
}

func consoleServiceToneColor(for index: Int) -> Color {
    let palette: [Color] = [
        Color.accentColor,
        Color.teal,
        Color.green,
        Color.orange,
        Color.purple,
        Color.secondary
    ]
    return palette[abs(index) % palette.count]
}

func consoleStructuredTokenColor(_ kind: StructuredTokenKind) -> Color {
    switch kind {
    case .key: return Color.accentColor
    case .string: return Color.green
    case .number: return Color.teal
    case .booleanNull: return Color.orange
    case .keyword: return Color.purple
    case .punctuation: return Color.secondary
    case .plain: return Color.primary
    }
}

func consoleSourceTone(_ source: LogSourceKind) -> Color {
    switch source {
    case .unifiedLog: return .purple
    case .file: return .accentColor
    case .supervised: return .green
    case .docker: return .teal
    }
}

func consoleSeverityColor(_ severity: LogSeverity) -> Color {
    switch severity {
    case .debug: return Color.secondary
    case .info: return Color.accentColor
    case .default: return Color.primary
    case .error: return Color.orange
    case .fault: return Color.red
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
        VStack(spacing: 8) {
            Picker("Category", selection: $store.consoleTab) {
                ForEach(RuntimeTab.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .pointingHandOnHover()

            HStack(spacing: 6) {
                RuntimeSearchField(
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
                    Label("Sort processes", systemImage: "arrow.up.arrow.down")
                        .labelStyle(.iconOnly)
                        .padding(3)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .runtimeHoverHighlight(cornerRadius: 4)
                .pointingHandOnHover()
                .help("Sort processes (\(store.consoleSortOrder.displayName))")

                Button {
                    Task { await store.refreshNow() }
                } label: {
                    AnimatedRefreshIcon(isRefreshing: store.isRefreshing, size: 12)
                        .padding(3)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .runtimeHoverHighlight(cornerRadius: 4)
                .pointingHandOnHover()
                .accessibilityLabel("Refresh process inventory")
                .help("Refresh process inventory")
            }

            HStack(spacing: 6) {
                Menu {
                    Button("New Project...") {
                        store.activeSavedProjectDraft = SavedProjectEditorDraft()
                    }
                    Button("Import mprocs.yaml...") {
                        onImportMprocs()
                    }
                } label: {
                    Label("Project", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .pointingHandOnHover()
                .help("Create a Saved Project or import mprocs.yaml")

                Spacer()

                Toggle("Show Ignored (\(store.ignoredProcessRules.count))", isOn: $store.showIgnoredConsoleItems)
                    .toggleStyle(.checkbox)
                    .disabled(store.ignoredProcessRules.isEmpty && !store.showIgnoredConsoleItems)
                    .pointingHandOnHover(!(store.ignoredProcessRules.isEmpty && !store.showIgnoredConsoleItems))
                    .help("Temporarily reveal ignored processes and containers in the sidebar")
            }

            if let errorMessage = store.lastErrorMessage {
                RuntimeNotice(
                    color: .orange,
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
                VStack(spacing: 6) {
                    Image(systemName: queryActive ? "line.3.horizontal.decrease.circle" : store.consoleTab.systemImage)
                        .font(.system(size: 20))
                        .foregroundStyle(Color.secondary.opacity(0.65))
                    Text(queryActive ? "No matching processes" : "No processes in \(store.consoleTab.displayName)")
                        .font(.callout)
                    Text(queryActive
                         ? "Try clearing the search query."
                         : "Switch tabs or create a Saved Project to get started.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .padding(.horizontal, 8)
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                let updatingContainerIDs = Set(
                    store.activeComposeStacks
                        .filter { store.displayState(forComposeStack: $0) == .updating }
                        .flatMap { $0.services.map(\.containerID) }
                )
                List(selection: $store.selectedConsoleItems) {
                    if !savedProjects.isEmpty {
                        Section {
                            ForEach(savedProjects) { projection in
                                savedProjectRows(projection, queryActive: expandMatches)
                            }
                        } header: {
                            Text("Saved Projects")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fontWeight(.semibold)
                        }
                    }

                    if !layout.projects.isEmpty {
                        Section {
                            ForEach(layout.projects) { group in
                                sidebarGroupRows(
                                    group,
                                    queryActive: expandMatches,
                                    updatingContainerIDs: updatingContainerIDs
                                )
                            }
                        } header: {
                            Text("Workspaces")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fontWeight(.semibold)
                        }
                    }

                    if !layout.other.isEmpty {
                        Section {
                            ForEach(layout.other) { group in
                                sidebarGroupRows(
                                    group,
                                    queryActive: expandMatches,
                                    updatingContainerIDs: updatingContainerIDs
                                )
                            }
                        } header: {
                            Text("Other")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fontWeight(.semibold)
                        }
                    }
                }
                .listStyle(.sidebar)
                .onDeleteCommand {
                    performDeleteKeyAction(on: store.selectedConsoleItems)
                }
            }
        }
        .padding(.top, 8)
        .padding(.horizontal, 8)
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
        let displayState = store.displayState(forSavedProject: projection)
        let isBusy = store.busySavedProjectIDs.contains(project.id)
        let isDropTarget = store.consoleDropTargetedProjectID == project.id
        let selectionState = store.consoleSavedProjectSelectionState(projection)

        return HStack(spacing: 6) {
            Button {
                store.toggleGroup(projection.groupID, kind: .project)
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .runtimeHoverHighlight(cornerRadius: 4)
            .pointingHandOnHover()
            .accessibilityLabel(isExpanded ? "Collapse \(project.name)" : "Expand \(project.name)")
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
                HStack(spacing: 6) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)

                    Text(project.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 4)

                    if selectionState != .none {
                        Image(systemName: selectionState == .all ? "checkmark" : "minus")
                            .accessibilityLabel(selectionState == .all ? "All selected" : "Partially selected")
                    }

                    Text("\(projection.runningCount)/\(projection.totalCount)")
                        .font(.caption.monospaced())
                        .foregroundStyle(projection.runningCount > 0 ? Color.green : Color.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .pointingHandOnHover()
            .help(
                projection.processes.isEmpty
                    ? (isExpanded ? "Collapse \(project.name)" : "Expand \(project.name)")
                    : "Select all \(projection.totalCount) process\(projection.totalCount == 1 ? "" : "es") in \(project.name) (Cmd/Shift-click to add or toggle)"
            )

            if displayState.isTransitioning || isBusy {
                RuntimeStatus(
                    state: displayState.isTransitioning ? displayState : .updating,
                    showTransitionLabel: true
                )
            } else {
                if projection.runningCount < projection.totalCount {
                    Button {
                        Task { await store.startProject(id: project.id) }
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .pointingHandOnHover()
                    .accessibilityLabel("Start All in \(project.name)")
                    .help("Start All in \(project.name)")
                }
                if projection.runningCount > 0 {
                    Button {
                        Task { await store.stopProject(id: project.id) }
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 9))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .tint(.red)
                    .pointingHandOnHover()
                    .accessibilityLabel("Stop All in \(project.name)")
                    .help("Stop All in \(project.name)")
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .background(isDropTarget ? Color.accentColor.opacity(0.18) : .clear)
        .runtimeHoverHighlight(cornerRadius: 6, isEnabled: !isDropTarget)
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
        let displayState = store.displayState(forSavedProcess: state)
        let isSelected = store.selectedConsoleItems.contains(.savedProcess(projectID: project.id, processID: proc.id))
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
            HStack(spacing: 6) {
                RuntimeStatus(state: displayState)

                ProcessIconView(
                    command: proc.command,
                    processName: proc.name,
                    executablePath: state.liveProcess?.executablePath ?? state.livePort?.executablePath,
                    isDocker: state.isDocker,
                    size: 15,
                    isDimmed: !state.isRunning && !displayState.isTransitioning
                )

                Text(proc.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)

                if let transitionLabel = displayState.compactTransitionLabel {
                    Text(transitionLabel)
                        .font(.caption)
                        .foregroundStyle(displayState == .stopping ? Color.orange : Color.accentColor)
                        .lineLimit(1)
                } else if !state.isRunning {
                    Text("Stopped")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                if let displayPort {
                    Text(displayPort)
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)
                } else if state.isRunning {
                    Text("—")
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            if (showFolderLabel && !folderName.isEmpty) || !proc.command.isEmpty {
                HStack(spacing: 4) {
                    if showFolderLabel && !folderName.isEmpty {
                        HStack(spacing: 3) {
                            Image(systemName: "folder.fill")
                                .accessibilityHidden(true)
                                .font(.system(size: 9))
                            Text(folderName)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .foregroundStyle(.secondary)
                    }

                    if !proc.command.isEmpty {
                        Text(proc.command)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }

            if let metricsText {
                Text(metricsText)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .runtimeHoverHighlight(cornerRadius: 6, isSelected: isSelected)
        .pointingHandOnHover()
        .help(tooltipText)
        .overlay(alignment: .top) {
            if isDropTarget {
                Rectangle()
                    .fill(Color.accentColor)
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
    private func sidebarGroupRows(
        _ group: RuntimeGroup,
        queryActive: Bool,
        updatingContainerIDs: Set<String>
    ) -> some View {
        if group.shouldFlattenInConsoleSidebar {
            if let container = group.containers.first {
                let groupContext = flattenedGroupContext(for: group, workingDirectory: container.workingDirectory)
                let item = container.target.sidebarItem
                containerSidebarRow(
                    container,
                    isUpdating: updatingContainerIDs.contains(container.containerID),
                    groupContext: groupContext
                )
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

            selectableGroupHeader(
                group,
                itemCount: itemCount,
                isExpanded: isExpanded,
                isUpdating: group.containers.contains { updatingContainerIDs.contains($0.containerID) }
            )
                .draggable(dragPayload(forGroup: group))
                .contextMenu {
                    liveItemsContextMenu(forItems: effectiveContextItems(forGroup: group))
                }

            if isExpanded {
                ForEach(group.containers) { container in
                    let item = container.target.sidebarItem
                    containerSidebarRow(
                        container,
                        isUpdating: updatingContainerIDs.contains(container.containerID),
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
        isExpanded: Bool,
        isUpdating: Bool
    ) -> some View {
        let selectionState = store.consoleGroupSelectionState(group)
        return HStack(spacing: 6) {
            Button {
                store.toggleGroup(group.id, kind: group.kind)
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .runtimeHoverHighlight(cornerRadius: 4)
            .pointingHandOnHover()
            .accessibilityLabel(isExpanded ? "Collapse \(group.title)" : "Expand \(group.title)")
            .help(isExpanded ? "Collapse \(group.title)" : "Expand \(group.title)")

            Button {
                let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
                let additive = flags.contains(.command) || flags.contains(.shift)
                store.selectConsoleGroup(group, additive: additive)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: sidebarGroupIconName(for: group.kind))
                        .font(.caption2)
                        .foregroundStyle(selectionState == .all ? Color.accentColor : Color.secondary)

                    Text(group.title)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let branch = group.folder?.worktree?.branch {
                        Text(branch)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if selectionState != .none {
                        Image(systemName: selectionState == .all ? "checkmark" : "minus")
                            .accessibilityLabel(selectionState == .all ? "All selected" : "Partially selected")
                    }

                    Text("\(itemCount)")
                        .font(.caption.monospaced())
                        .foregroundStyle(selectionState == .all ? Color.primary : Color.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .pointingHandOnHover()
            .help("Select all \(itemCount) items in \(group.title) (Cmd/Shift-click to add or toggle)")

            if isUpdating {
                RuntimeStatus(state: .updating, showTransitionLabel: true)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .runtimeHoverHighlight(cornerRadius: 6, isSelected: selectionState == .all)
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
        isUpdating: Bool,
        groupContext: FlattenedGroupContext? = nil
    ) -> some View {
        let isIgnored = store.isIgnored(item)
        let isSelected = store.selectedConsoleItems.contains(item.target.sidebarItem)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                ProcessIconView(
                    processName: item.imageName,
                    composeServiceName: item.serviceName,
                    isDocker: true,
                    size: 15,
                    isDimmed: item.state.lowercased() != "running"
                )
                Text(item.serviceName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if isIgnored {
                    Text("Ignored")
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                }
                Spacer()
                if isUpdating {
                    RuntimeStatus(state: .updating, showTransitionLabel: true)
                        .fixedSize()
                } else {
                    Text(item.state)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 6) {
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
                                .font(.caption.monospaced())
                                .lineLimit(1)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    Text(item.projectName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !item.publishedPorts.isEmpty {
                    Text(item.publishedPorts.map { ":\($0)" }.joined(separator: ", "))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .runtimeHoverHighlight(cornerRadius: 6, isSelected: isSelected)
        .pointingHandOnHover()
    }

    private func processSidebarRow(
        _ proc: SystemProcess,
        groupContext: FlattenedGroupContext? = nil
    ) -> some View {
        let isIgnored = store.isIgnored(proc)
        let displayState = store.displayState(forHostProcess: proc)
        let isSelected = store.selectedConsoleItems.contains(.hostProcess(pid: proc.pid))
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                ProcessIconView(
                    command: proc.commandLine,
                    processName: proc.name,
                    executablePath: proc.executablePath,
                    size: 15
                )

                Text(proc.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)

                if displayState.isTransitioning {
                    RuntimeStatus(state: displayState, showTransitionLabel: true)
                } else if proc.isSupervised {
                    Text("Supervised")
                        .font(.caption)
                        .foregroundStyle(Color.green)
                }

                if isIgnored {
                    Text("Ignored")
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                }

                Spacer(minLength: 4)

                Text("PID \(String(proc.pid))")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            if let groupContext {
                HStack(spacing: 4) {
                    Image(systemName: groupContext.iconName)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Text(groupContext.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let branch = groupContext.branch {
                        Text(branch)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
            }

            HStack(spacing: 6) {
                Text("\(proc.formattedCPU) • \(proc.formattedMemory)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)

                if proc.uid == 0 {
                    Text("root")
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                }

                Spacer(minLength: 4)

                if !proc.listeningPorts.isEmpty {
                    Text(proc.listeningPorts.prefix(3).map { ":\($0)" }.joined(separator: " "))
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .runtimeHoverHighlight(cornerRadius: 6, isSelected: isSelected)
        .pointingHandOnHover()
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
        Button("Edit Project...") {
            store.openEditProject(id: project.id)
        }
        savedProjectFileActions(
            export: { onExportMprocs(project) },
            delete: { store.deleteSavedProject(id: project.id) }
        )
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
            Divider()
            Button("Edit Process...") {
                store.openEditSavedProcess(projectID: project.id, processID: state.process.id)
            }
            Button("Edit Project...") {
                store.openEditProject(id: project.id)
            }
            savedProjectFileActions(
                export: { onExportMprocs(project) },
                delete: { store.deleteSavedProject(id: project.id) }
            )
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

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                RuntimeSearchField(
                    placeholder: store.logSearchMode == .filter
                        ? "Filter log messages, subsystem, category..."
                        : "Find in logs (keeps context)...",
                    text: $store.logSearchQuery
                )
                .frame(minWidth: 65)

                Picker("Search mode", selection: $store.logSearchMode) {
                    ForEach(LogSearchMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .pointingHandOnHover()

                if !trimmedQuery.isEmpty {
                    let countLabel: String = {
                        if searchIndex.totalCount == 0 {
                            return "0 matches"
                        }
                        let clamped = ((store.activeSearchMatchIndex % searchIndex.totalCount) + searchIndex.totalCount) % searchIndex.totalCount
                        return "\(clamped + 1)/\(searchIndex.totalCount)"
                    }()

                    Text(store.isLogSearchPending ? "Searching…" : countLabel)
                        .font(.caption.monospaced())
                        .foregroundStyle(store.isLogSearchPending || searchIndex.totalCount > 0 ? Color.primary : Color.red)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .fixedSize(horizontal: true, vertical: false)

                    Button {
                        store.stepDisplayedMatch(delta: -1)
                    } label: {
                        Image(systemName: "chevron.up")
                            .padding(3)
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.mini)
                    .disabled(store.isLogSearchPending || searchIndex.totalCount == 0)
                    .runtimeHoverHighlight(cornerRadius: 4, isEnabled: !(store.isLogSearchPending || searchIndex.totalCount == 0))
                    .pointingHandOnHover(!(store.isLogSearchPending || searchIndex.totalCount == 0))
                    .accessibilityLabel("Previous match")
                    .help("Previous match")

                    Button {
                        store.stepDisplayedMatch(delta: 1)
                    } label: {
                        Image(systemName: "chevron.down")
                            .padding(3)
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.mini)
                    .disabled(store.isLogSearchPending || searchIndex.totalCount == 0)
                    .runtimeHoverHighlight(cornerRadius: 4, isEnabled: !(store.isLogSearchPending || searchIndex.totalCount == 0))
                    .pointingHandOnHover(!(store.isLogSearchPending || searchIndex.totalCount == 0))
                    .accessibilityLabel("Next match")
                    .help("Next match")
                }
            }

            WrappingLayout {
                Picker("Source", selection: $store.logSourceFilter) {
                    Text("All Sources").tag(LogSourceFilter.all)
                    ForEach(store.logMetadata.activeSources, id: \.self) { source in
                        Text(source.displayName).tag(LogSourceFilter.specific(source))
                    }
                }
                .labelsHidden()
                .frame(width: 130)
                .pointingHandOnHover()

                Picker("Severity", selection: $store.minimumLogSeverity) {
                    ForEach(LogSeverity.allCases, id: \.self) { sev in
                        Text(sev == .debug ? "All (Debug+)" : "\(sev.displayName)+").tag(sev)
                    }
                }
                .labelsHidden()
                .frame(width: 118)
                .pointingHandOnHover()

                if !store.logMetadata.targets.isEmpty && store.logMetadata.targets.allSatisfy(\.stdoutOnly) {
                    Text("Stdout only")
                } else {
                    Toggle("Process only", isOn: $store.processLogsOnly)
                        .toggleStyle(.checkbox)
                        .pointingHandOnHover()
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
                .buttonStyle(.bordered)
                .controlSize(.small)
                .pointingHandOnHover()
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
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(!store.hasDisplayedRows)
                .pointingHandOnHover(store.hasDisplayedRows)

                let canSendToNotes = store.consoleDetailTab == .logs && !store.selectedLogEntryIDs.isEmpty
                Button {
                    store.sendLogEntriesToNotes()
                } label: {
                    Label("Send to Notes", systemImage: "note.text")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!canSendToNotes)
                .pointingHandOnHover(canSendToNotes)

                Menu {
                    Button("Send to Notes") {
                        store.sendLogEntriesToNotes()
                    }
                    Button("Send with Context (±5 lines)") {
                        if let targetSeq = store.lastSelectedLogEntryID ?? store.selectedLogEntryIDs.sorted().last {
                            store.sendLogEntryWithContextToNotes(entrySequence: targetSeq)
                        }
                    }
                } label: {
                    Label("±5", systemImage: "note.text.badge.plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(!canSendToNotes)
                .pointingHandOnHover(canSendToNotes)
                .help("Send with Context (±5 lines)")

                Menu {
                    Button {
                        store.exportDisplayedLogs()
                    } label: {
                        Label("Copy for AI", systemImage: "doc.on.clipboard")
                    }
                    .disabled(!store.hasDisplayedRows && store.logMetadata.targets.isEmpty)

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
                    Label("AI", systemImage: "sparkles")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .pointingHandOnHover()

                Button {
                    store.clearConsoleLogs()
                    store.clearLogEntrySelection()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!store.hasLogEntries)
                .pointingHandOnHover(store.hasLogEntries)
            }
        }
    }
}

// MARK: - Log Notes Workbench

private enum NoteJSONInspectorMode: String, CaseIterable {
    case formatted = "Formatted"
    case tree = "Tree"
}

private struct ConsoleLogNotesView: View {
    @Bindable var store: RuntimeStore

    var body: some View {
        let notes = store.filteredLogNotes
        let total = store.logNotes.count
        let isComparingTwo = store.compareNoteIDs.count == 2
        let timings = store.noteTimings(for: notes)

        VStack(spacing: 0) {
            workbenchToolbar(visibleCount: notes.count, totalCount: total)

            if let aiStatus = store.aiExportStatusMessage {
                Divider()
                RuntimeNotice(
                    color: .accentColor,
                    systemImage: "sparkles",
                    message: aiStatus,
                    trailingAction: {
                        Button {
                            store.aiExportStatusMessage = nil
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.mini)
                        .pointingHandOnHover()
                        .accessibilityLabel("Dismiss")
                    }
                )
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }

            if total > 0 && !isComparingTwo {
                Divider()
                facetFilterBar
            }

            if store.compareNoteIDs.count == 1 {
                Divider()
                singleCompareBanner
            }

            Divider()

            if isComparingTwo {
                ConsoleLogNotesDiffView(store: store)
            } else if total == 0 {
                emptyNotesState
            } else if notes.isEmpty {
                noMatchingNotesState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(notes) { note in
                            ConsoleLogNoteCardView(
                                store: store,
                                note: note,
                                timingInfo: timings[note.id]
                            )
                        }
                    }
                    .padding(12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func workbenchToolbar(visibleCount: Int, totalCount: Int) -> some View {
        WrappingLayout(horizontalSpacing: 8, verticalSpacing: 6) {
            RuntimeSearchField(placeholder: "Search Notes", text: $store.notesSearchQuery)
                .frame(width: 156)

            Text(store.hasActiveNotesFilters
                 ? "\(visibleCount) of \(totalCount) notes"
                 : "\(totalCount) \(totalCount == 1 ? "note" : "notes")")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Button {
                _ = store.createScratchpadNote()
            } label: {
                Label("New Note", systemImage: "plus")
            }
            .buttonStyle(.bordered)
            .pointingHandOnHover()
            .help("Create a freeform scratchpad note")

            Button {
                _ = store.pasteClipboardAsNote()
            } label: {
                Label("Paste", systemImage: "doc.on.clipboard")
            }
            .buttonStyle(.bordered)
            .keyboardShortcut("v", modifiers: [.command, .shift])
            .pointingHandOnHover()
            .help("Paste clipboard contents as a new scratchpad note (⌘⇧V)")

            Button {
                store.setAllLogNotesCollapsed(!store.areAllLogNotesCollapsed)
            } label: {
                Label(
                    store.areAllLogNotesCollapsed ? "Expand All" : "Collapse All",
                    systemImage: store.areAllLogNotesCollapsed
                        ? "rectangle.expand.vertical"
                        : "rectangle.compress.vertical"
                )
            }
            .buttonStyle(.bordered)
            .disabled(totalCount == 0)
            .pointingHandOnHover(totalCount > 0)

            Menu {
                Button("Copy as Markdown") {
                    store.copyNotesAsMarkdown()
                }
                .disabled(visibleCount == 0)

                Button("Copy All Lines") {
                    store.copyAllLogNotes()
                }
                .disabled(visibleCount == 0)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(visibleCount == 0)
            .pointingHandOnHover(visibleCount > 0)

            Menu {
                Button {
                    store.exportNotesToAI()
                } label: {
                    Label("Copy for AI", systemImage: "doc.on.clipboard")
                }
                .disabled(visibleCount == 0)

                Divider()

                if store.installedAICLIs.isEmpty {
                    Button("No AI CLI detected (claude, codex, gemini, opencode)") {}
                        .disabled(true)
                } else {
                    ForEach(store.installedAICLIs) { agent in
                        Button {
                            store.exportNotesToAI(agent: agent)
                        } label: {
                            Label("Open in \(agent.cli.displayName)", systemImage: "terminal")
                        }
                        .disabled(visibleCount == 0)
                    }
                }

                Divider()

                Button("Refresh AI CLIs") {
                    store.refreshInstalledAICLIs()
                }
            } label: {
                Label("Send Notes to AI...", systemImage: "sparkles")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(visibleCount == 0)
            .pointingHandOnHover(visibleCount > 0)

            Button("Clear Notes", role: .destructive) {
                store.clearLogNotes()
            }
            .disabled(totalCount == 0)
            .pointingHandOnHover(totalCount > 0)
        }
        .controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var facetFilterBar: some View {
        let services = store.availableNoteServices
        let tags = LogNoteEntry.normalizedTags(LogNoteEntry.presetTags + store.availableNoteTags)
        return WrappingLayout(horizontalSpacing: 8, verticalSpacing: 6) {
            Menu {
                Button("All Services") { store.notesServiceFilter = nil }
                if !services.isEmpty {
                    Divider()
                    ForEach(services, id: \.self) { service in
                        Button {
                            store.notesServiceFilter = service
                        } label: {
                            if store.notesServiceFilter == service {
                                Label(service, systemImage: "checkmark")
                            } else {
                                Text(service)
                            }
                        }
                    }
                }
            } label: {
                Text(store.notesServiceFilter.map { "Service: \($0)" } ?? "Service: All")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Picker("Kind", selection: $store.notesPayloadFilter) {
                ForEach(LogNotePayloadFilter.allCases, id: \.self) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Menu {
                Button("All Severities") { store.notesSeverityFilter = nil }
                Divider()
                ForEach(LogSeverity.allCases, id: \.self) { severity in
                    Button {
                        store.notesSeverityFilter = severity
                    } label: {
                        if store.notesSeverityFilter == severity {
                            Label(severity.displayName, systemImage: "checkmark")
                        } else {
                            Text(severity.displayName)
                        }
                    }
                }
            } label: {
                Text(store.notesSeverityFilter.map { "Severity: \($0.displayName)" } ?? "Severity: All")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Menu {
                Button("All Tags") { store.notesTagFilter = nil }
                Divider()
                ForEach(tags, id: \.self) { tag in
                    Button {
                        store.notesTagFilter = tag
                    } label: {
                        if store.notesTagFilter?.caseInsensitiveCompare(tag) == .orderedSame {
                            Label(tag, systemImage: "checkmark")
                        } else {
                            Text(tag)
                        }
                    }
                }
            } label: {
                Text(store.notesTagFilter.map { "Tag: \($0)" } ?? "Tag: All")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            if store.hasActiveNotesFilters {
                Button("Reset Filters") {
                    store.resetNotesFilters()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Color.accentColor)
                .pointingHandOnHover()
            }
        }
        .controlSize(.small)
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.02))
    }

    private var singleCompareBanner: some View {
        let selectedTitle = store.compareNoteIDs.first
            .flatMap { id in store.logNotes.first { $0.id == id } }
            .map { $0.title ?? $0.serviceLabel ?? $0.formattedTimestamp } ?? "1 note"
        return HStack(spacing: 8) {
            Image(systemName: "arrow.left.arrow.right")
                .foregroundStyle(Color.accentColor)
            Text("Comparing \(selectedTitle) — select Compare on a second note.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("Cancel") {
                store.clearNoteComparison()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .pointingHandOnHover()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.08))
    }

    private var emptyNotesState: some View {
        VStack(spacing: 12) {
            ContentUnavailableView(
                "No Notes",
                systemImage: "note.text",
                description: Text("Send entries from Logs, create a scratchpad note, or paste JSON/SQL from your clipboard.")
            )
            HStack(spacing: 8) {
                Button {
                    _ = store.createScratchpadNote()
                } label: {
                    Label("New Note", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    _ = store.pasteClipboardAsNote()
                } label: {
                    Label("Paste as Note", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noMatchingNotesState: some View {
        VStack(spacing: 10) {
            ContentUnavailableView(
                "No Matching Notes",
                systemImage: "magnifyingglass",
                description: Text("Try a different search or clear active facet filters.")
            )
            if store.hasActiveNotesFilters {
                Button("Reset Filters") {
                    store.resetNotesFilters()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ConsoleLogNoteCardView: View {
    @MainActor
    private final class CardUIState: ObservableObject {
        @Published var showingTagPopover = false
        @Published var customTagInput = ""
        @Published var jsonViewMode: NoteJSONInspectorMode = .formatted
        @Published var isHeightExpanded = false
        @Published var expandedSQLFields: Set<Int> = []
        @Published var isContextExpanded = false
        @Published var expandedJWTIDs: Set<String> = []
        @Published var expandedEpochIDs: Set<String> = []
        @Published var expandedURLIDs: Set<String> = []
    }

    let store: RuntimeStore
    let note: LogNoteEntry
    let timingInfo: LogNoteTimingInfo?

    @FocusState private var editingAnnotation: Bool
    @StateObject private var ui = CardUIState()

    private var query: String {
        store.notesSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let analysis = store.noteAnalysis(note.id)
        let content = analysis?.structured ?? store.structuredLogNote(note.id)

        VStack(alignment: .leading, spacing: 8) {
            if note.isCollapsed {
                collapsedHeader(content)
            } else {
                header(content)
                tagBar
                if note.origin == .scratchpad {
                    scratchpadEditor
                }
                if let content {
                    structuredContent(content, analysis: analysis)
                } else if note.origin != .scratchpad {
                    message
                }
                if let insights = analysis?.insights, !insights.isEmpty {
                    developerInsightsSection(insights)
                }
                if !note.contextLines.isEmpty {
                    contextLinesSection
                }
                annotationField
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(store.compareNoteIDs.contains(note.id)
                      ? Color.accentColor.opacity(0.06)
                      : Color.primary.opacity(0.035))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(store.compareNoteIDs.contains(note.id)
                              ? Color.accentColor.opacity(0.45)
                              : Color.primary.opacity(0.1))
                .allowsHitTesting(false)
        }
    }

    private func collapsedHeader(_ content: LogNoteStructuredContent?) -> some View {
        let preview = [
            note.title?.trimmingCharacters(in: .whitespacesAndNewlines),
            note.annotation.trimmingCharacters(in: .whitespacesAndNewlines),
            note.message
        ]
            .compactMap { $0 }
            .first { !$0.isEmpty } ?? ""

        return HStack(spacing: 7) {
            Button {
                store.toggleLogNoteCollapsed(id: note.id)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .pointingHandOnHover()
            .help("Expand note")

            highlighted(note.formattedTimestamp)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)

            if note.origin == .scratchpad {
                Text("Scratchpad")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.purple.opacity(0.15), in: Capsule())
                    .foregroundStyle(.purple)
            } else if let service = note.serviceLabel {
                highlighted(service)
                    .font(.caption.monospaced())
                    .foregroundStyle(consoleServiceToneColor(for: note.serviceColorIndex ?? 0))
            }

            if let timingInfo {
                timingBadge(timingInfo)
            }

            if let parsed = content?.parsed {
                Text(parsed.kind.pillLabel)
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(parsed.kind == .json ? Color.accentColor : Color.teal)
            }

            ForEach(note.tags.prefix(3), id: \.self) { tag in
                Text(tag)
                    .font(.caption2)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
            }

            Text(preview)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            compareButton

            Button(role: .destructive) {
                store.deleteLogNote(id: note.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            store.toggleLogNoteCollapsed(id: note.id)
        }
    }

    private func header(_ content: LogNoteStructuredContent?) -> some View {
        let canJump = store.canJumpToLiveLog(note)
        let isBaseline = store.timingBaselineNoteID == note.id
        return WrappingLayout(horizontalSpacing: 7, verticalSpacing: 5) {
            Button {
                store.toggleLogNoteCollapsed(id: note.id)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .pointingHandOnHover()
            .help("Collapse note")

            highlighted(note.formattedTimestamp)
                .foregroundStyle(.secondary)

            if note.origin == .scratchpad {
                Text("Scratchpad")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.purple.opacity(0.15), in: Capsule())
                    .foregroundStyle(.purple)
            }

            if let service = note.serviceLabel {
                highlighted(service)
                    .foregroundStyle(consoleServiceToneColor(for: note.serviceColorIndex ?? 0))
            }
            highlighted(note.source.displayName)
                .foregroundStyle(consoleSourceTone(note.source))
            highlighted(note.severity.displayName)
                .foregroundStyle(consoleSeverityColor(note.severity))
            if let subsystem = note.subsystem {
                highlighted(note.category.map { "\(subsystem):\($0)" } ?? subsystem)
                    .foregroundStyle(.secondary)
            } else if let category = note.category {
                highlighted(category)
                    .foregroundStyle(.secondary)
            }
            if let parsed = content?.parsed {
                Text(parsed.kind.pillLabel)
                    .foregroundStyle(parsed.kind == .json ? Color.accentColor : Color.teal)
                    .fontWeight(.semibold)
            }

            if let timingInfo {
                timingBadge(timingInfo)
            }

            Button {
                store.toggleTimingBaseline(id: note.id)
            } label: {
                Label(
                    isBaseline ? "Baseline" : "Set Baseline",
                    systemImage: isBaseline ? "pin.fill" : "pin"
                )
            }
            .buttonStyle(.bordered)
            .tint(isBaseline ? .orange : nil)
            .controlSize(.mini)
            .pointingHandOnHover()
            .help("Set as Timing Baseline")

            compareButton

            if note.origin == .logEntry {
                Button {
                    store.jumpToLiveLog(for: note)
                } label: {
                    Label("Jump to Log", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(!canJump)
                .pointingHandOnHover(canJump)
                .help(canJump
                      ? "Switch to Logs tab and scroll to this entry"
                      : "Source log entry is no longer in the active live buffer")
            }

            Menu {
                if content != nil {
                    Button("Copy Formatted") { store.copyLogNoteFormatted(note) }
                    Button("Copy Raw") { store.copyLogNoteRaw(note) }
                }
                Button("Copy Full Line") { store.copyLogNoteFullLine(note) }
                Divider()
                Button("Copy as Markdown") { store.copyNotesAsMarkdown(noteID: note.id) }
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Menu {
                Button("Copy for AI") {
                    store.exportNotesToAI(noteID: note.id)
                }
                Divider()
                if store.installedAICLIs.isEmpty {
                    Button("No AI CLI detected") {}
                        .disabled(true)
                } else {
                    ForEach(store.installedAICLIs) { agent in
                        Button("Open in \(agent.cli.displayName)") {
                            store.exportNotesToAI(agent: agent, noteID: note.id)
                        }
                    }
                }
            } label: {
                Label("Send to AI...", systemImage: "sparkles")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Button(role: .destructive) {
                store.deleteLogNote(id: note.id)
            } label: {
                Label("Delete Note", systemImage: "trash")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("Delete Note")
        }
        .font(.caption.monospaced())
        .controlSize(.small)
    }

    private var compareButton: some View {
        let selected = store.compareNoteIDs.contains(note.id)
        return Button {
            store.toggleCompareNote(id: note.id)
        } label: {
            Label(selected ? "Comparing" : "Compare", systemImage: "arrow.left.arrow.right")
        }
        .buttonStyle(.bordered)
        .tint(selected ? .accentColor : nil)
        .controlSize(.mini)
        .pointingHandOnHover()
    }

    private func timingBadge(_ info: LogNoteTimingInfo) -> some View {
        Text(info.badgeText)
            .font(.caption2.monospaced().weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(
                (info.isBaseline ? Color.orange : Color.secondary).opacity(0.14),
                in: Capsule()
            )
            .foregroundStyle(info.isBaseline ? Color.orange : Color.secondary)
    }

    private var tagBar: some View {
        WrappingLayout(horizontalSpacing: 6, verticalSpacing: 4) {
            ForEach(note.tags, id: \.self) { tag in
                HStack(spacing: 4) {
                    highlighted(tag)
                        .font(.caption2.weight(.medium))
                    Button {
                        store.removeLogNoteTag(id: note.id, tag: tag)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
            }

            Button {
                ui.showingTagPopover.toggle()
            } label: {
                Label("Tag", systemImage: "plus")
                    .font(.caption2)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .pointingHandOnHover()
            .popover(isPresented: $ui.showingTagPopover, arrowEdge: .bottom) {
                tagPopoverContent
            }
        }
    }

    private var tagPopoverContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tags")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            WrappingLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(LogNoteEntry.presetTags, id: \.self) { preset in
                    let active = note.tags.contains { $0.caseInsensitiveCompare(preset) == .orderedSame }
                    Button {
                        if active {
                            store.removeLogNoteTag(id: note.id, tag: preset)
                        } else {
                            store.addLogNoteTag(id: note.id, tag: preset)
                        }
                    } label: {
                        Label(preset, systemImage: active ? "checkmark" : "tag")
                    }
                    .buttonStyle(.bordered)
                    .tint(active ? .accentColor : nil)
                    .controlSize(.mini)
                }
            }
            .frame(maxWidth: 240, alignment: .leading)

            HStack(spacing: 6) {
                TextField("Custom tag", text: $ui.customTagInput)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .onSubmit { addCustomTag() }
                Button("Add") { addCustomTag() }
                    .controlSize(.small)
                    .disabled(ui.customTagInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(10)
        .frame(width: 260)
    }

    private func addCustomTag() {
        let trimmed = ui.customTagInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addLogNoteTag(id: note.id, tag: trimmed)
        ui.customTagInput = ""
    }

    private var scratchpadEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(
                "Note title (optional)",
                text: Binding(
                    get: { note.title ?? "" },
                    set: { store.updateScratchpadNote(id: note.id, title: $0) }
                )
            )
            .textFieldStyle(.plain)
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))

            TextField(
                "Paste JSON, SQL, stack trace, or write debugging notes...",
                text: Binding(
                    get: { note.message },
                    set: { store.updateScratchpadNote(id: note.id, message: $0) }
                ),
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.callout.monospaced())
            .lineLimit(2...10)
            .padding(6)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
        }
    }

    private var message: some View {
        highlighted(note.message)
            .font(.callout.monospaced())
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var annotationField: some View {
        let annotationMatches = !query.isEmpty && note.annotation.localizedCaseInsensitiveContains(query)
        return VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topLeading) {
                TextField(
                    "Add an annotation",
                    text: Binding(
                        get: { note.annotation },
                        set: { store.updateLogNoteAnnotation(id: note.id, annotation: $0) }
                    ),
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .foregroundStyle(annotationMatches && !editingAnnotation ? Color.clear : Color.primary)
                .focused($editingAnnotation)

                if annotationMatches && !editingAnnotation {
                    highlighted(note.annotation)
                        .fixedSize(horizontal: false, vertical: true)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }

            if annotationMatches && editingAnnotation {
                highlighted(note.annotation)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .font(.callout)
        .padding(6)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
    }

    private func structuredContent(
        _ content: LogNoteStructuredContent,
        analysis: LogNotePreparedAnalysis?
    ) -> some View {
        let parsed = content.parsed
        let expanded = note.expandNestedJSON ? content.nestedJSON : nil
        let formatted = expanded?.formatted ?? parsed.formattedPayload
        let fields = parsed.embeddedSQLFields
        let containsContext = note.origin != .scratchpad
            && note.message.trimmingCharacters(in: .whitespacesAndNewlines) != parsed.rawPayload
        let matchesOriginal = note.origin != .scratchpad
            && !query.isEmpty
            && note.message.localizedCaseInsensitiveContains(query)
            && !formatted.localizedCaseInsensitiveContains(query)
            && !fields.contains { $0.formattedPayload.localizedCaseInsensitiveContains(query) }

        return VStack(alignment: .leading, spacing: 8) {
            if containsContext || matchesOriginal {
                message
            }

            WrappingLayout(horizontalSpacing: 7, verticalSpacing: 5) {
                if parsed.kind == .json {
                    Picker("JSON View", selection: $ui.jsonViewMode) {
                        ForEach(NoteJSONInspectorMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }

                if content.nestedJSON != nil {
                    Button(note.expandNestedJSON ? "Raw JSON Strings" : "Expand Nested JSON") {
                        store.toggleLogNoteNestedJSONExpansion(id: note.id)
                    }
                }

                if parsed.kind == .sql {
                    Button("Copy Formatted SQL") { store.copyLogNoteFormatted(note) }
                    Button("Copy Raw SQL") { store.copyLogNoteRaw(note) }
                    if analysis?.runnableSQL != nil {
                        Button("Copy Runnable SQL") { store.copyNoteRunnableSQL(note) }
                            .tint(.teal)
                    }
                }

                if ui.jsonViewMode == .formatted || parsed.kind == .sql {
                    Button(ui.isHeightExpanded ? "Compact Height" : "Expand Height") {
                        ui.isHeightExpanded.toggle()
                    }
                }
            }
            .controlSize(.mini)

            if parsed.kind == .json && ui.jsonViewMode == .tree {
                ConsoleJSONTreeInspectorView(
                    rawJSON: parsed.rawPayload,
                    expandNestedJSON: note.expandNestedJSON,
                    query: query
                )
            } else {
                ConsoleLogNoteCodeBlock(
                    formatted: formatted,
                    tokens: expanded?.tokens ?? parsed.tokens,
                    query: query,
                    isHeightExpanded: ui.isHeightExpanded
                )
                .id("\(note.expandNestedJSON)-\(ui.isHeightExpanded)")
            }

            if parsed.kind == .sql, let runnable = analysis?.runnableSQL {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Runnable SQL")
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.teal)
                    ConsoleLogNoteCodeBlock(
                        formatted: runnable,
                        tokens: LogStructuredContentParser.tokenizeSQL(runnable),
                        query: query,
                        isHeightExpanded: ui.isHeightExpanded
                    )
                }
            }

            ForEach(fields.indices, id: \.self) { index in
                let field = fields[index]
                let runnable = analysis?.embeddedRunnableSQL[index]
                let sqlExpanded = ui.expandedSQLFields.contains(index)
                VStack(alignment: .leading, spacing: 4) {
                    WrappingLayout(horizontalSpacing: 7, verticalSpacing: 5) {
                        highlighted("Embedded SQL (\(field.keyPath))")
                            .font(.caption.monospaced().weight(.semibold))
                        Button("Copy Formatted SQL") { store.copyLogNoteSQL(note, fieldIndex: index) }
                        Button("Copy Raw SQL") { store.copyLogNoteSQL(note, fieldIndex: index, raw: true) }
                        if runnable != nil {
                            Button("Copy Runnable SQL") { store.copyNoteRunnableSQL(note, fieldIndex: index) }
                                .tint(.teal)
                        }
                        Button(sqlExpanded ? "Compact Height" : "Expand Height") {
                            if sqlExpanded {
                                ui.expandedSQLFields.remove(index)
                            } else {
                                ui.expandedSQLFields.insert(index)
                            }
                        }
                    }
                    .controlSize(.mini)

                    ConsoleLogNoteCodeBlock(
                        formatted: field.formattedPayload,
                        tokens: field.tokens,
                        query: query,
                        isHeightExpanded: sqlExpanded
                    )

                    if let runnable {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Runnable SQL Preview")
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.teal)
                            ConsoleLogNoteCodeBlock(
                                formatted: runnable,
                                tokens: LogStructuredContentParser.tokenizeSQL(runnable),
                                query: query,
                                isHeightExpanded: sqlExpanded
                            )
                        }
                    }
                }
            }
        }
    }

    private func developerInsightsSection(_ insights: LogNoteDeveloperInsights) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WrappingLayout(horizontalSpacing: 6, verticalSpacing: 5) {
                ForEach(insights.jwts) { jwt in
                    let isExpanded = ui.expandedJWTIDs.contains(jwt.id)
                    Button {
                        toggleID(jwt.id, in: &ui.expandedJWTIDs)
                    } label: {
                        Label("JWT · \(jwt.expiryStatus.label)", systemImage: "key.fill")
                    }
                    .buttonStyle(.bordered)
                    .tint(jwt.expiryStatus.isExpired ? .red : .green)
                    .controlSize(.mini)
                    .pointingHandOnHover()
                    .help(isExpanded ? "Hide decoded JWT" : "Inspect decoded JWT header and claims")
                }

                ForEach(insights.epochs) { epoch in
                    let label = epoch.fieldName.map { "Epoch (\($0))" } ?? "Epoch \(epoch.rawValue)"
                    Button {
                        toggleID(epoch.id, in: &ui.expandedEpochIDs)
                    } label: {
                        Label(label, systemImage: "clock")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .pointingHandOnHover()
                }

                ForEach(insights.urls) { url in
                    Button {
                        toggleID(url.id, in: &ui.expandedURLIDs)
                    } label: {
                        Label("URL (\(url.queryParameters.count) params)", systemImage: "link")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .pointingHandOnHover()
                }

                ForEach(insights.sourceLocations) { loc in
                    let label = loc.column.map { "\(loc.displayPath):\(loc.line):\($0)" } ?? "\(loc.displayPath):\(loc.line)"
                    Button {
                        store.openSourceLocationInIDE(loc)
                    } label: {
                        Label(label, systemImage: "doc.text.magnifyingglass")
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .controlSize(.mini)
                    .pointingHandOnHover()
                    .help("Open \(loc.resolvedPath) at line \(loc.line) in IDE")
                }
            }

            ForEach(insights.jwts.filter { ui.expandedJWTIDs.contains($0.id) }) { jwt in
                jwtInspectorCard(jwt)
            }

            ForEach(insights.epochs.filter { ui.expandedEpochIDs.contains($0.id) }) { epoch in
                epochInspectorCard(epoch)
            }

            ForEach(insights.urls.filter { ui.expandedURLIDs.contains($0.id) }) { url in
                urlInspectorCard(url)
            }
        }
    }

    private func jwtInspectorCard(_ jwt: DecodedJWTInsight) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Decoded JWT (\(jwt.expiryStatus.label))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(jwt.expiryStatus.isExpired ? .red : .green)
                Spacer()
                Button("Copy Payload") { copyStringToPasteboard(jwt.payloadJSON) }
                    .controlSize(.mini)
                Button("Copy Token") { copyStringToPasteboard(jwt.rawToken) }
                    .controlSize(.mini)
            }
            if let iat = jwt.issuedAtFormatted {
                Text("iat: \(iat)").font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            if let exp = jwt.expiresAtFormatted {
                Text("exp: \(exp)").font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            if let nbf = jwt.notBeforeFormatted {
                Text("nbf: \(nbf)").font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            Text("Header")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(jwt.headerJSON)
                .font(.caption.monospaced())
                .textSelection(.enabled)
            Text("Claims")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(jwt.payloadJSON)
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
    }

    private func epochInspectorCard(_ epoch: DecodedEpochInsight) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(epoch.fieldName.map { "Unix Epoch (\($0) = \(epoch.rawValue))" } ?? "Unix Epoch (\(epoch.rawValue))")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button("Copy UTC") { copyStringToPasteboard(epoch.utcISO8601) }
                    .controlSize(.mini)
                Button("Copy Local") { copyStringToPasteboard(epoch.localFormatted) }
                    .controlSize(.mini)
            }
            Text("UTC:   \(epoch.utcISO8601)")
                .font(.caption.monospaced())
                .textSelection(.enabled)
            Text("Local: \(epoch.localFormatted)")
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
    }

    private func urlInspectorCard(_ url: DecodedURLInsight) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(url.baseURL)
                    .font(.caption.monospaced().weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Copy Base URL") { copyStringToPasteboard(url.baseURL) }
                    .controlSize(.mini)
                Button("Copy Full URL") { copyStringToPasteboard(url.rawURL) }
                    .controlSize(.mini)
            }
            ForEach(url.queryParameters) { param in
                HStack(alignment: .top, spacing: 8) {
                    Text(param.name)
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(minWidth: 90, alignment: .leading)
                    Text(param.value)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    Spacer(minLength: 4)
                    Button {
                        copyStringToPasteboard(param.value)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.mini)
                    .help("Copy parameter value")
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
    }

    private var contextLinesSection: some View {
        let primaryIdx = note.contextLines.firstIndex(where: \.isPrimary) ?? 0
        let beforeCount = primaryIdx
        let afterCount = max(0, note.contextLines.count - 1 - primaryIdx)
        let radiusLabel = max(beforeCount, afterCount)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button {
                    ui.isContextExpanded.toggle()
                } label: {
                    Label(
                        "Context (±\(radiusLabel) lines · \(note.contextLines.count) total)",
                        systemImage: ui.isContextExpanded ? "chevron.down" : "chevron.right"
                    )
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .pointingHandOnHover()

                Spacer(minLength: 0)

                Button("Copy Context") {
                    let formatted = note.contextLines.map { line in
                        let marker = line.isPrimary ? "> " : "  "
                        let svc = line.serviceLabel.map { " [\($0)]" } ?? ""
                        return "\(marker)[\(line.formattedTimestamp)]\(svc) [\(line.source.shortBadgeLabel)] [\(line.severity.displayName)] \(line.message)"
                    }.joined(separator: "\n")
                    copyStringToPasteboard(formatted)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .pointingHandOnHover()
            }

            if ui.isContextExpanded {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(note.contextLines) { ctx in
                        HStack(alignment: .top, spacing: 6) {
                            Text(ctx.isPrimary ? ">" : " ")
                                .foregroundStyle(ctx.isPrimary ? Color.accentColor : .secondary)
                            Text(ctx.formattedTimestamp)
                                .foregroundStyle(.secondary)
                            if let svc = ctx.serviceLabel {
                                Text("[\(svc)]")
                                    .foregroundStyle(.secondary)
                            }
                            Text(ctx.message)
                                .foregroundStyle(ctx.isPrimary ? .primary : .secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .font(.caption.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(ctx.isPrimary ? Color.accentColor.opacity(0.12) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private func toggleID(_ id: String, in set: inout Set<String>) {
        if set.contains(id) {
            set.remove(id)
        } else {
            set.insert(id)
        }
    }

    private func highlighted(_ value: String) -> Text {
        Text(LogSearchHighlighter.highlightedString(value, query: query))
    }
}

private struct ConsoleJSONTreeInspectorView: View {
    @MainActor
    private final class TreeState: ObservableObject {
        @Published var rootNode: JSONTreeNode?
        @Published var collapsedPaths: Set<String> = []
    }

    let rawJSON: String
    let expandNestedJSON: Bool
    let query: String

    @StateObject private var treeState = TreeState()

    var body: some View {
        let taskKey = "\(rawJSON.hashValue)-\(expandNestedJSON)"
        Group {
            if let rootNode = treeState.rootNode {
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ConsoleJSONTreeNodeRows(
                            node: rootNode,
                            depth: 0,
                            query: query,
                            collapsedPaths: $treeState.collapsedPaths
                        )
                    }
                    .padding(7)
                }
                .frame(minHeight: 120, maxHeight: 340)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .padding(10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
        .task(id: taskKey) {
            let built = await Task.detached(priority: .userInitiated) { [rawJSON, expandNestedJSON] in
                JSONTreeBuilder.build(from: rawJSON, expandNestedJSON: expandNestedJSON)
            }.value
            guard !Task.isCancelled else { return }
            treeState.rootNode = built
        }
    }
}

private struct ConsoleJSONTreeNodeRows: View {
    let node: JSONTreeNode
    let depth: Int
    let query: String
    @Binding var collapsedPaths: Set<String>

    var body: some View {
        let isCollapsed = collapsedPaths.contains(node.jsonPath)
        HStack(spacing: 6) {
            if node.isContainer {
                Button {
                    if isCollapsed {
                        collapsedPaths.remove(node.jsonPath)
                    } else {
                        collapsedPaths.insert(node.jsonPath)
                    }
                } label: {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                }
                .buttonStyle(.borderless)
            } else {
                Spacer().frame(width: 12)
            }

            Text(LogSearchHighlighter.highlightedString(node.key, query: query))
                .font(.caption.monospaced().weight(.semibold))
                .foregroundStyle(Color.accentColor)

            Text(":")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)

            Text(LogSearchHighlighter.highlightedString(node.displayValue, query: query))
                .font(.caption.monospaced())
                .foregroundStyle(valueColor(for: node.kind))
                .lineLimit(1)

            Spacer(minLength: 8)

            Button("Path") {
                copyStringToPasteboard(node.jsonPath)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("Copy JSONPath: \(node.jsonPath)")

            Button("Value") {
                copyStringToPasteboard(node.copyValue)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("Copy formatted value")
        }
        .padding(.leading, CGFloat(depth * 14))

        if node.isContainer && !isCollapsed {
            ForEach(node.children) { child in
                ConsoleJSONTreeNodeRows(
                    node: child,
                    depth: depth + 1,
                    query: query,
                    collapsedPaths: $collapsedPaths
                )
            }
        }
    }

    private func valueColor(for kind: JSONTreeNodeValueKind) -> Color {
        switch kind {
        case .object, .array: return .secondary
        case .string: return .green
        case .number: return .orange
        case .bool, .null: return .purple
        }
    }
}

private struct ConsoleLogNotesDiffView: View {
    @Bindable var store: RuntimeStore

    var body: some View {
        let leftNote = store.compareNoteIDs.first.flatMap { id in store.logNotes.first { $0.id == id } }
        let rightNote = store.compareNoteIDs.dropFirst().first.flatMap { id in store.logNotes.first { $0.id == id } }

        VStack(spacing: 0) {
            HStack(spacing: 10) {
                diffSideHeader(label: "Left", note: leftNote)
                Button {
                    store.swapComparedNotes()
                } label: {
                    Label("Swap", systemImage: "arrow.left.arrow.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .pointingHandOnHover()

                diffSideHeader(label: "Right", note: rightNote)

                Spacer(minLength: 8)

                Picker("Diff Mode", selection: $store.noteDiffChangesOnly) {
                    Text("Changes Only").tag(true)
                    Text("Full Context").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                Button {
                    store.copyNoteDiffToClipboard()
                } label: {
                    Label("Copy Diff", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.activeNoteDiff == nil)

                Button("Done") {
                    store.clearNoteComparison()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(10)
            .background(Color.primary.opacity(0.03))

            Divider()

            if store.isComputingNoteDiff {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Computing diff...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let diff = store.activeNoteDiff {
                diffBody(diff)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func diffSideHeader(label: String, note: LogNoteEntry?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
            if let note {
                let title = note.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                let summary = (title?.isEmpty == false ? title : nil)
                    ?? (note.annotation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : note.annotation)
                    ?? note.serviceLabel
                    ?? note.source.displayName
                Text("\(note.formattedTimestamp) · \(summary)")
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Text("Missing")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private func diffBody(_ diff: LogNoteDiffResult) -> some View {
        switch diff.payload {
        case let .semanticJSON(entries, isTruncated):
            let visible = store.noteDiffChangesOnly
                ? entries.filter { $0.change != .unchanged }
                : entries
            VStack(spacing: 0) {
                if isTruncated {
                    RuntimeNotice(
                        color: .orange,
                        systemImage: "exclamationmark.triangle",
                        message: "Large JSON payload diff truncated at \(LogNoteDiffEngine.maxSemanticEntries) nodes."
                    )
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                }
                if visible.isEmpty {
                    ContentUnavailableView(
                        "No Semantic Differences",
                        systemImage: "checkmark.circle",
                        description: Text("Both JSON payloads are structurally identical (object key ordering ignored).")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(visible) { entry in
                                semanticDiffRow(entry)
                            }
                        }
                        .padding(12)
                    }
                }
            }

        case let .lineDiff(rows):
            let visible = store.noteDiffChangesOnly
                ? rows.filter { $0.kind != .unchanged }
                : rows
            if visible.isEmpty {
                ContentUnavailableView(
                    "No Line Differences",
                    systemImage: "checkmark.circle",
                    description: Text("Both formatted payloads are identical.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(visible) { row in
                            lineDiffRowView(row)
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private func semanticDiffRow(_ entry: JSONDiffEntry) -> some View {
        let badgeColor: Color = {
            switch entry.change {
            case .added: return .green
            case .removed: return .red
            case .modified: return .orange
            case .unchanged: return .secondary
            }
        }()
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(entry.change.badgeLabel)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(badgeColor.opacity(0.15), in: Capsule())
                    .foregroundStyle(badgeColor)

                Text(entry.path)
                    .font(.caption.monospaced().weight(.semibold))
                    .textSelection(.enabled)

                Spacer(minLength: 0)

                Button("Copy Path") {
                    copyStringToPasteboard(entry.path)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            if let left = entry.leftValue {
                Text("- \(left)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            }
            if let right = entry.rightValue, entry.change != .unchanged {
                Text("+ \(right)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.green)
                    .textSelection(.enabled)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
    }

    private func lineDiffRowView(_ row: LineDiffRow) -> some View {
        let bgColor: Color = {
            switch row.kind {
            case .added: return Color.green.opacity(0.12)
            case .removed: return Color.red.opacity(0.12)
            case .unchanged: return .clear
            }
        }()
        let symbol: String = {
            switch row.kind {
            case .added: return "+"
            case .removed: return "-"
            case .unchanged: return " "
            }
        }()
        let leftNum = row.leftLineNumber.map(String.init) ?? ""
        let rightNum = row.rightLineNumber.map(String.init) ?? ""

        return HStack(spacing: 8) {
            Text(leftNum)
                .frame(width: 34, alignment: .trailing)
                .foregroundStyle(.secondary)
            Text(rightNum)
                .frame(width: 34, alignment: .trailing)
                .foregroundStyle(.secondary)
            Text(symbol)
                .foregroundStyle(row.kind == .added ? .green : (row.kind == .removed ? .red : .secondary))
            Text(row.text)
                .textSelection(.enabled)
                .fixedSize()
            Spacer(minLength: 0)
        }
        .font(.caption.monospaced())
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .background(bgColor)
    }
}

private struct ConsoleLogNoteCodeBlock: View {
    private final class Highlight: ObservableObject {
        @Published var value: (query: String, text: AttributedString)?
    }

    let formatted: String
    let tokens: [StructuredToken]
    let query: String
    var isHeightExpanded: Bool = false
    @StateObject private var highlight = Highlight()

    var body: some View {
        let lineCount = formatted.utf8.lazy.filter { $0 == 10 }.count + 1
        let visibleLines = isHeightExpanded ? lineCount : min(lineCount, 14)
        let visibleText = highlight.value?.query == query ? highlight.value?.text : nil

        Group {
            if isHeightExpanded {
                ScrollView(.horizontal) {
                    Text(visibleText ?? AttributedString(formatted))
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .fixedSize()
                        .padding(7)
                }
            } else {
                ScrollView([.horizontal, .vertical]) {
                    Text(visibleText ?? AttributedString(formatted))
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .fixedSize()
                        .padding(7)
                }
                .frame(height: CGFloat(visibleLines * 17 + 16))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
        .task(id: query) {
            let query = query
            let worker = Task.detached(priority: .userInitiated) { [tokens] in
                LogSearchHighlighter.highlightedStructuredString(
                    tokens: tokens,
                    query: query,
                    colorForToken: consoleStructuredTokenColor
                )
            }
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            highlight.value = (query, result)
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

        if LogViewport.enabled {
            ZStack(alignment: .topLeading) {
                LogViewport(store: store, sessionID: store.logMetadata.sessionID, entries: entries, showService: showServiceBadge,
                            query: trimmedQuery, active: searchIndex.activeLocation(at: store.activeSearchMatchIndex),
                            selection: store.selectedLogEntryIDs, expanded: store.expandedStructuredViewModes,
                            paused: store.isLogTailPaused, findToken: store.searchScrollRequestToken)
                    .background(Color(nsColor: .textBackgroundColor))

                if entries.isEmpty {
                    emptyLogStateView
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(16)
                        .background(Color(nsColor: .textBackgroundColor))
                }
            }
        } else {
            swiftList(entries: store.displayedLogEntries, trimmedQuery: trimmedQuery, searchIndex: searchIndex, showServiceBadge: showServiceBadge)
        }
    }

    @ViewBuilder
    private var emptyLogStateView: some View {
        if !store.hasLogEntries && store.isAttachingLogStream {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Attaching to log stream...")
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(!store.hasLogEntries
                     ? "Waiting for log entries..."
                     : "No log entries match the current filters.")
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func swiftList(entries: [LogEntry], trimmedQuery: String, searchIndex: LogSearchIndex,
                           showServiceBadge: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                if entries.isEmpty {
                    emptyLogStateView
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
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
                    .padding(12)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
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
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .pointingHandOnHover()
                    .padding(12)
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

// Keep a useful message column even after asynchronous JSON/SQL controls appear.
// The same threshold is used by the paged AppKit renderer.
enum LogRowMetrics {
    static let minimumInlineMessageWidth: CGFloat = 220
}

private struct LogLineLayout: Layout {
    private func frames(width: CGFloat, subviews: Subviews) -> (metadata: CGRect, message: CGRect) {
        let metadata = subviews[0]
        let message = subviews[1]
        let ideal = metadata.sizeThatFits(.unspecified)
        let inline = width >= ideal.width + 8 + LogRowMetrics.minimumInlineMessageWidth
        let header = inline ? ideal : metadata.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let x = inline ? header.width + 8 : 0
        let y = inline ? 0 : header.height + 2
        let messageWidth = max(0, width - x)
        let messageSize = message.sizeThatFits(ProposedViewSize(width: messageWidth, height: nil))
        return (
            CGRect(origin: .zero, size: header),
            CGRect(x: x, y: y, width: messageWidth, height: messageSize.height)
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count >= 2 else { return .zero }
        guard let width = proposal.width, width.isFinite else {
            let meta = subviews[0].sizeThatFits(.unspecified)
            let msg = subviews[1].sizeThatFits(.unspecified)
            return CGSize(width: meta.width + 8 + msg.width, height: max(meta.height, msg.height))
        }
        guard width > 0 else { return .zero }
        let row = frames(width: width, subviews: subviews)
        return CGSize(width: width, height: max(row.metadata.maxY, row.message.maxY))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count >= 2, bounds.width > 0 else { return }
        let row = frames(width: bounds.width, subviews: subviews)
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(row.metadata.size))
        subviews[1].place(at: CGPoint(x: bounds.minX + row.message.minX, y: bounds.minY + row.message.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(row.message.size))
    }
}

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

    private var message: Text {
        if !searchQuery.isEmpty, highlights?.0 == token, let highlighted = highlights?.1 {
            return Text(highlighted)
        }
        return Text(verbatim: entry.message.isEmpty ? " " : entry.message)
    }

    private var metadata: some View {
        WrappingLayout(horizontalSpacing: 8, verticalSpacing: 3) {
            Text(entry.formattedTimestamp)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)

            if showServiceBadge, let serviceLabel = entry.serviceLabel {
                let svcColor = consoleServiceToneColor(for: entry.serviceColorIndex ?? 0)
                Text("[\(serviceLabel)]")
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(svcColor)
                    .lineLimit(1)
                    .frame(maxWidth: 110, alignment: .leading)
                    .help(serviceLabel)
            }

            Text(entry.source.shortBadgeLabel)
                .font(.caption.monospaced())
                .foregroundStyle(consoleSourceTone(entry.source))
                .lineLimit(1)
                .frame(maxWidth: 120, alignment: .leading)
                .help(entry.source.displayName)

            Text(entry.severity.displayName)
                .font(.caption.monospaced().weight(.semibold))
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(consoleSeverityColor(entry.severity))

            if let subsystem = entry.subsystem {
                let meta = entry.category.map { "\(subsystem):\($0)" } ?? subsystem
                Text("[\(meta)]")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 180, alignment: .leading)
                    .help(meta)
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
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(badgeInfo.primaryKind == .json ? Color.accentColor : Color.teal)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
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
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(Color.teal)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .fixedSize(horizontal: true, vertical: false)
                    .help(sqlActive ? "Collapse embedded SQL" : "Expand formatted SQL from log string")
                }
            }
        }
    }

    var body: some View {
        #if CONSOLE_BENCHMARK
        ConsoleBenchmark.configured += 1
        #endif
        return VStack(alignment: .leading, spacing: 4) {
            LogLineLayout {
                metadata
                message
                    .font(.callout.monospaced())
                    .foregroundStyle(entry.severity >= .error ? consoleSeverityColor(entry.severity) : Color.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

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
                ? Color.accentColor.opacity(0.18)
                : Color.clear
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

            let overrideSeq: UInt64? = store.selectedLogEntryIDs.contains(entry.sequence) ? nil : entry.sequence
            let count = store.selectedLogEntryIDs.count
            Button(overrideSeq == nil && count > 1 ? "Send \(count) Selected to Notes" : "Send to Notes") {
                store.sendLogEntriesToNotes(entrySequenceOverride: overrideSeq)
            }
            Button("Send with Context (±5 lines)") {
                store.sendLogEntryWithContextToNotes(entrySequence: entry.sequence)
            }

            Menu("Send to AI...") {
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
            WrappingLayout {
                Text(headerTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if parsed.hasEmbeddedSQL {
                    Button {
                        store.openOrToggleStructuredLogEntry(entry.sequence, mode: .primary)
                    } label: {
                        Text("JSON")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button {
                        store.openOrToggleStructuredLogEntry(entry.sequence, mode: .embeddedSQL)
                    } label: {
                        Text("SQL")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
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
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Button("Copy Formatted") {
                    copyStringToPasteboard(activeFormattedPayload)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button("Copy Raw") {
                    copyStringToPasteboard(activeRawPayload)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    store.toggleExpandedStructuredLogEntry(entry.sequence)
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
                .accessibilityLabel("Collapse")
                .help("Collapse")
            }

            ScrollView([.vertical, .horizontal]) {
                Text(highlighted ?? AttributedString(activeFormattedPayload))
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(maxHeight: 240)
        }
        .padding(.leading, 8)
        .padding(.vertical, 4)
    }
}
