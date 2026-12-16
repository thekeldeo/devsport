import AppKit
import DevBarCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class ConsoleImportSheetState: ObservableObject {
    @Published var packageJSONItem: PackageJSONImportSheetItem?
}

struct ProcessConsoleWindowView: View {
    @Bindable var store: RuntimeStore
    var onRegisterWindowOpeners: ((@escaping @MainActor () -> Void, @escaping @MainActor () -> Void) -> Void)? = nil
    @StateObject private var noteSession = NoteEditorSession()
    @StateObject private var importSheetState = ConsoleImportSheetState()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        NavigationSplitView {
            ConsoleSidebarView(
                store: store,
                onImportProject: importProjectFile,
                onImportPackageJSON: importPackageJSON,
                onExportProject: exportProjectJSON
            )
            .navigationSplitViewColumnWidth(min: 240, ideal: 310, max: 440)
        } detail: {
            detailView
        }
        .frame(minWidth: 680, minHeight: 460)
        .onAppear {
            if let onRegisterWindowOpeners {
                onRegisterWindowOpeners(
                    { [openWindow] in
                        openWindow(id: "console")
                    },
                    { [openSettings] in
                        openSettings()
                    }
                )
            } else if store.onOpenConsoleWindow == nil {
                store.onOpenConsoleWindow = { [openWindow] in
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "console")
                }
            }
            store.setConsoleWindowOpen(true)
        }
        #if CONSOLE_BENCHMARK
        .onChange(of: store.consoleTab) { ConsoleTrace.event("TabUpdate") }
        .onChange(of: store.consoleSearchQuery) { ConsoleTrace.event("InputUpdate") }
        .onChange(of: store.refreshCount) { ConsoleTrace.event("SidebarUpdate") }
        #endif
        .onDisappear {
            noteSession.close(in: store.documents)
            store.setConsoleWindowOpen(false)
        }
        .sheet(item: $store.activeSavedProjectDraft) { initialDraft in
            SavedProjectEditorView(store: store, initialDraft: initialDraft)
        }
        .sheet(item: $importSheetState.packageJSONItem) { item in
            PackageJSONImportSheet(store: store, initialPreview: item.preview)
        }
    }

    // MARK: - Detail Console

    private var detailView: some View {
        let showingNotes = store.consoleDetailTab == .notes
        return VStack(spacing: 0) {
            HStack {
                Picker("Console detail", selection: $store.consoleDetailTab) {
                    Text(ConsoleDetailTab.logs.displayName).tag(ConsoleDetailTab.logs)
                    Text(ConsoleDetailTab.notes.displayName)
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
                    NotesView(documents: store.documents, session: noteSession,
                              copyMarkdown: { store.copyNotesAsMarkdown() },
                              export: { store.exportNotesToAI() })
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
        let displayName = project.displayLabel(for: proc)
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
                        Text(displayName)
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
                            Button {
                                Task { await store.startSavedProcess(proc) }
                            } label: {
                                Label("Start", systemImage: "play.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.green)
                            .controlSize(.small)
                            .disabled(!canStart)
                            .pointingHandOnHover(canStart)
                            .help("Start \(project.displayLabel(for: proc))")
                        }
                    }

                    Button("Edit Process...") {
                        store.openEditSavedProcess(projectID: project.id, processID: proc.id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .pointingHandOnHover()
                    .help("Edit command, folder, and port for \(proc.name)")

                    Button("Edit Project...") {
                        store.openEditProject(id: project.id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .pointingHandOnHover()
                    .help("Edit processes in \(project.name)")

                    Menu("Project Actions") {
                        savedProjectFileActions(
                            export: { exportProjectJSON(for: project) },
                            delete: { store.deleteSavedProject(id: project.id) }
                        )
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.small)
                    .pointingHandOnHover()
                    .help("Export or delete \(project.name)")

                    Button {
                        store.removeSavedProcesses([.savedProcess(projectID: project.id, processID: proc.id)])
                    } label: {
                        Label("Remove from Project", systemImage: "trash")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(.red)
                    .pointingHandOnHover()
                    .help("Remove \(project.displayLabel(for: proc)) from \(project.name)")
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
                            .help("Reveal working directory in Finder")

                            Button("Editor") {
                                store.openInIDE(workspacePath: proc.workingDirectory)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .pointingHandOnHover()
                            .help("Open working directory in your editor")

                            Button("Terminal") {
                                store.openInTerminal(workspacePath: proc.workingDirectory, command: nil)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .pointingHandOnHover()
                            .help("Open working directory in Terminal")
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
                    description: Text("Click Start to launch this process under Devsport supervision and stream its output here.")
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

                WrappingLayout(horizontalSpacing: 8, verticalSpacing: 6) {
                    if !summary.stoppedSavedRefs.isEmpty {
                        Button {
                            Task { await store.startSavedProcesses(summary.stoppedSavedRefs) }
                        } label: {
                            Label("Start", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .controlSize(.small)
                        .pointingHandOnHover()
                        .help("Start \(summary.stoppedSavedRefs.count) stopped process\(summary.stoppedSavedRefs.count == 1 ? "" : "es")")
                    }
                    if !summary.runningSavedRefs.isEmpty {
                        Button {
                            Task { await store.stopSavedProcesses(summary.runningSavedRefs) }
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                        .pointingHandOnHover()
                        .help("Stop \(summary.runningSavedRefs.count) running process\(summary.runningSavedRefs.count == 1 ? "" : "es")")
                    }
                    if !summary.terminableHostPIDs.isEmpty {
                        Button {
                            Task { await store.terminateHostProcesses(summary.terminableHostPIDs) }
                        } label: {
                            Label("Terminate", systemImage: "xmark.octagon.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(.red)
                        .pointingHandOnHover()
                        .help("Terminate \(summary.terminableHostPIDs.count) selected live process\(summary.terminableHostPIDs.count == 1 ? "" : "es")")
                    }
                    if !summary.hostProcesses.isEmpty {
                        Button {
                            store.openCreateProjectEditor(fromHostProcesses: summary.hostProcesses)
                        } label: {
                            Label("Save Project...", systemImage: "folder.badge.plus")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .pointingHandOnHover()
                        .help("Save selected live processes as a new project")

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
                            .help("Add selected live processes to an existing project")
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
                            .help("Move selected processes to another project")
                        }
                        Button {
                            store.removeSavedProcesses(items)
                        } label: {
                            Label("Remove", systemImage: "trash")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(.red)
                        .pointingHandOnHover()
                        .help("Remove \(summary.savedRefs.count) selected process\(summary.savedRefs.count == 1 ? "" : "es") from saved projects")
                    }
                    if summary.hasIgnorableLiveItems {
                        Button("Ignore") {
                            store.ignoreConsoleItems(items)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .pointingHandOnHover()
                        .help("Hide selected live processes from the sidebar")
                    }
                    if summary.hasIgnoredLiveItems {
                        Button("Un-ignore") {
                            store.unignoreConsoleItems(items)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .pointingHandOnHover()
                        .help("Restore selected ignored processes to the sidebar")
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
                    .frame(width: 8, height: 8)
                Text(descriptor.serviceLabel)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(isMuted ? Color.secondary : color)
                    .strikethrough(isMuted)
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(isMuted ? Color.secondary : color.opacity(0.85))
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
                            .help("Relaunch this process under supervision to capture its output")
                        }

                        if let proc, proc.uid == getuid() || getuid() == 0 {
                            Button {
                                Task { await store.terminateSelectedProcess() }
                            } label: {
                                Label("Terminate", systemImage: "xmark.octagon.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .tint(.red)
                            .pointingHandOnHover()
                            .help("Terminate this process")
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
                        .help("Reveal working directory in Finder")

                        Button("Editor") {
                            store.openInIDE(workspacePath: cwd)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .pointingHandOnHover()
                        .help("Open working directory in your editor")

                        Button("Terminal") {
                            store.openInTerminal(workspacePath: cwd, command: nil)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .pointingHandOnHover()
                        .help("Open working directory in Terminal")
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
            ? "Relaunch Supervised to capture stdout and stderr."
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

    private func importProjectFile() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Import Saved Project (JSON or mprocs.yaml)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType.json, UTType.yaml, UTType(filenameExtension: "yml")].compactMap { $0 }

        if panel.runModal() == .OK, let url = panel.url {
            do {
                _ = try store.importSavedProject(from: url)
            } catch {
                store.lastErrorMessage = error.localizedDescription
            }
        }
    }

    private func importPackageJSON() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Import package.json"
        panel.message = "Choose a package.json file to select scripts for your Saved Project."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType.json]

        if panel.runModal() == .OK, let url = panel.url {
            do {
                let preview = try PackageJSONImporter.inspect(fileURL: url)
                importSheetState.packageJSONItem = PackageJSONImportSheetItem(preview: preview)
            } catch {
                store.lastErrorMessage = error.localizedDescription
            }
        }
    }

    private func exportProjectJSON(for project: SavedProject) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.title = "Export \(project.name) as JSON"
        let trimmedName = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseFileName = trimmedName.isEmpty ? "devsport-project" : trimmedName
        panel.nameFieldStringValue = "\(baseFileName).json"
        panel.allowedContentTypes = [UTType.json]

        if panel.runModal() == .OK, let url = panel.url {
            do {
                try store.exportSavedProject(id: project.id, toJSONURL: url)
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
    Button("Export JSON...", action: export)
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
        Color(nsColor: .systemCyan),
        Color(nsColor: .systemOrange),
        Color(nsColor: .systemPink),
        Color(nsColor: .systemGreen),
        Color(nsColor: .systemPurple),
        Color(nsColor: .systemYellow),
        Color(nsColor: .systemBlue),
        Color(nsColor: .systemRed)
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
    let onImportProject: () -> Void
    let onImportPackageJSON: () -> Void
    let onExportProject: (SavedProject) -> Void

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
                    Button("Import package.json...") {
                        onImportPackageJSON()
                    }
                    Button("Import Project (JSON / YAML)...") {
                        onImportProject()
                    }
                } label: {
                    Label("Project", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .pointingHandOnHover()
                .help("Create a Saved Project or import from package.json, JSON, or mprocs.yaml")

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
            let offlineStacks = store.consoleOfflineComposeStacks
            let historyItems = store.consoleHistoryItems
            let queryActive = !store.consoleSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let expandMatches = queryActive && (searchExpansion.active || !store.hasLogEntries)
            if savedProjects.isEmpty && layout.projects.isEmpty && layout.other.isEmpty && offlineStacks.isEmpty && historyItems.isEmpty {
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

                    if !offlineStacks.isEmpty || !historyItems.isEmpty {
                        consoleHistorySection(
                            offlineStacks: offlineStacks,
                            historyItems: historyItems,
                            queryActive: expandMatches
                        )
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
                if projection.hasStoppedDefaultProcesses {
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
        let displayName = project.displayLabel(for: proc)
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

                Text(displayName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)

                if let transitionLabel = displayState.compactTransitionLabel {
                    Text(transitionLabel)
                        .font(.caption)
                        .foregroundStyle(displayState == .stopping ? Color.orange : Color.accentColor)
                        .lineLimit(1)
                } else if !state.isRunning {
                    Text(proc.startByDefault ? "Stopped" : "Manual")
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
            store.openEditProject(id: project.id)
        }
        savedProjectFileActions(
            export: { onExportProject(project) },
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
                export: { onExportProject(project) },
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

    // MARK: - Collapsible History / Offline Section

    @ViewBuilder
    private func consoleHistorySection(
        offlineStacks: [ComposeStack],
        historyItems: [HistoryRowProjection],
        queryActive: Bool
    ) -> some View {
        let tab = store.consoleTab
        let totalCount = offlineStacks.count + historyItems.count
        let title = tab == .docker ? "Offline" : "History"
        let isExpanded = store.isConsoleHistoryExpanded(
            for: tab,
            queryActive: queryActive,
            hasMatches: totalCount > 0
        )

        Section {
            if isExpanded {
                ForEach(offlineStacks) { stack in
                    offlineComposeStackSidebarRow(stack)
                        .contextMenu {
                            offlineComposeStackContextMenu(stack)
                        }
                }

                ForEach(historyItems) { row in
                    historySidebarRow(row)
                        .contextMenu {
                            historySidebarContextMenu(row)
                        }
                }
            }
        } header: {
            HStack(spacing: 4) {
                Button {
                    store.toggleConsoleHistoryExpanded(for: tab)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .frame(width: 10)
                        Text(title)
                            .font(.caption)
                            .fontWeight(.semibold)
                        Text("(\(totalCount))")
                            .font(.caption.monospaced())
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .pointingHandOnHover()
                .accessibilityLabel(isExpanded ? "Collapse \(title)" : "Expand \(title)")
                .help(isExpanded ? "Collapse \(title)" : "Expand \(title)")

                Spacer(minLength: 4)

                if isExpanded && !historyItems.isEmpty {
                    Button("Clear") {
                        store.clearStoppedHistory()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .runtimeHoverHighlight(cornerRadius: 4)
                    .pointingHandOnHover()
                    .help("Clear stopped history entries")
                }
            }
        }
    }

    private func offlineComposeStackSidebarRow(_ stack: ComposeStack) -> some View {
        let displayState = store.displayState(forComposeStack: stack)
        let isBusy = store.busyStackIDs.contains(stack.id)
        let manifestLabel = stack.manifestPath
            .map { URL(fileURLWithPath: $0).lastPathComponent } ?? "compose.yaml"
        let statusText: String = switch stack.status {
        case .stopped: "Stopped"
        case .daemonOffline: "Daemon offline"
        case .transitioning: "Updating"
        case .running: "Running"
        case .partial: "Partial"
        }

        return HStack(spacing: 6) {
            RuntimeStatus(state: displayState)

            ProcessIconView(
                isDocker: true,
                size: 14,
                isDimmed: true
            )

            VStack(alignment: .leading, spacing: 1) {
                Text(stack.projectName)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("\(manifestLabel) • \(statusText)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            if displayState == .updating || isBusy || stack.status == .transitioning {
                RuntimeStatus(state: .updating, showTransitionLabel: true)
            } else if stack.status == .stopped {
                Button {
                    Task { await store.performComposeAction(.start, on: stack) }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
                .runtimeHoverHighlight(cornerRadius: 4)
                .pointingHandOnHover()
                .accessibilityLabel("Start \(stack.projectName)")
                .help("Start \(stack.projectName)")
            } else if stack.status == .daemonOffline {
                Text("Offline")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func offlineComposeStackContextMenu(_ stack: ComposeStack) -> some View {
        if stack.status == .stopped {
            Button("Start") {
                Task { await store.performComposeAction(.start, on: stack) }
            }
            Divider()
        }

        let dir = stack.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !dir.isEmpty {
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

    private func historySidebarRow(_ row: HistoryRowProjection) -> some View {
        let displayState = store.displayState(forHistoryRow: row)
        let isBusy = store.busyHistoryIDs.contains(row.id)
        let abbreviatedDir = row.workingDirectory.map { ($0 as NSString).abbreviatingWithTildeInPath }
        let subtitleParts = [row.command, abbreviatedDir].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }

        return HStack(spacing: 6) {
            RuntimeStatus(state: displayState)

            ProcessIconView(
                command: row.command,
                processName: row.processName,
                isDocker: row.isDocker,
                size: 14,
                isDimmed: !displayState.isTransitioning
            )

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(row.processName)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(":\(String(row.port))")
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                }
                if !subtitleParts.isEmpty {
                    Text(subtitleParts.joined(separator: " • "))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 4)

            if displayState.isTransitioning || isBusy {
                RuntimeStatus(
                    state: displayState.isTransitioning ? displayState : .starting,
                    showTransitionLabel: true
                )
            } else {
                if row.canRelaunch {
                    Button {
                        Task { await store.runHistoryRow(row) }
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.mini)
                    .runtimeHoverHighlight(cornerRadius: 4)
                    .pointingHandOnHover()
                    .accessibilityLabel("Run \(row.processName)")
                    .help("Run \(row.processName)")
                }

                Button {
                    store.removeHistoryItem(id: row.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
                .runtimeHoverHighlight(cornerRadius: 4)
                .pointingHandOnHover()
                .accessibilityLabel("Remove from history")
                .help("Remove from history")
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func historySidebarContextMenu(_ row: HistoryRowProjection) -> some View {
        if row.canRelaunch {
            Button("Run") {
                Task { await store.runHistoryRow(row) }
            }
        }

        if let dir = row.workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines), !dir.isEmpty {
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

        Divider()
        Button("Remove from History", role: .destructive) {
            store.removeHistoryItem(id: row.id)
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
                Picker("Severity", selection: $store.minimumLogSeverity) {
                    ForEach(LogSeverity.allCases, id: \.self) { sev in
                        Text(sev == .debug ? "All (Debug+)" : "\(sev.displayName)+").tag(sev)
                    }
                }
                .labelsHidden()
                .frame(width: 118)
                .pointingHandOnHover()
                .help("Filter logs by minimum severity level")

                if store.logMetadata.activeSources.contains(.unifiedLog) {
                    Toggle("Process only", isOn: $store.processLogsOnly)
                        .toggleStyle(.checkbox)
                        .pointingHandOnHover()
                        .help("Hide system unified logs and show only process output")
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

                HStack(spacing: 1) {
                    Button {
                        store.copyPrimaryLogs()
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!store.hasDisplayedRows)
                    .pointingHandOnHover(store.hasDisplayedRows)
                    .help("Copy selection, or visible logs if nothing is selected (⌘C)")

                    Menu {
                        Button("Copy Visible") {
                            store.copyDisplayedLogs(.visible)
                        }
                        .disabled(!store.hasDisplayedRows)

                        Button("Copy Errors Only") {
                            store.copyDisplayedLogs(.errors)
                        }
                        .disabled(!store.hasDisplayedErrors)
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 4)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(!store.hasDisplayedRows)
                    .pointingHandOnHover(store.hasDisplayedRows)
                    .accessibilityLabel("More copy options")
                    .help("Copy presets (Copy Visible, Copy Errors Only)")
                }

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
                .help("Send selected log entries to Notes (⇧⌘N)")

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
                .help("Export or open logs in an AI CLI")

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
                .help("Clear displayed logs")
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
        if LogViewport.enabled {
            let viewport = follow.viewport(for: store)
            ZStack(alignment: .topLeading) {
                viewport
                    .background(Color(nsColor: .textBackgroundColor))

                if store.consoleDetailTab == .logs && viewport.entries.isEmpty {
                    emptyLogStateView
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(16)
                        .background(Color(nsColor: .textBackgroundColor))
                }
            }
        } else if store.consoleDetailTab == .logs {
            swiftList(entries: store.displayedLogEntries,
                      trimmedQuery: store.displayedLogQuery.trimmingCharacters(in: .whitespacesAndNewlines),
                      searchIndex: store.displayedLogIndex, showServiceBadge: store.logMetadata.targets.count > 1)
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

    // Keep the mounted native view and its anchor, but unsubscribe from row
    // publication until the user returns to Logs.
    private var retained: LogViewport?
    func viewport(for store: RuntimeStore) -> LogViewport {
        if store.consoleDetailTab == .notes, let retained { return retained }
        let current = LogViewport(
            store: store, sessionID: store.logMetadata.sessionID, entries: store.displayedLogRows,
            showService: store.logMetadata.targets.count > 1,
            query: store.displayedLogQuery.trimmingCharacters(in: .whitespacesAndNewlines),
            active: store.displayedLogIndex.activeLocation(at: store.activeSearchMatchIndex),
            selection: store.selectedLogEntryIDs, expanded: store.expandedStructuredViewModes,
            paused: store.isLogTailPaused, findToken: store.searchScrollRequestToken
        )
        retained = current
        return current
    }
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
                    .font(.caption.monospaced().weight(.bold))
                    .foregroundStyle(svcColor)
                    .lineLimit(1)
                    .frame(maxWidth: 220, alignment: .leading)
                    .help(serviceLabel)
            }

            if entry.source != .supervised {
                Text(entry.source.shortBadgeLabel)
                    .font(.caption.monospaced())
                    .foregroundStyle(consoleSourceTone(entry.source))
                    .lineLimit(1)
                    .frame(maxWidth: 120, alignment: .leading)
                    .help(entry.source.displayName)
            }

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
            Button("Copy") {
                store.copyPrimaryLogs(rowOverride: entry)
            }

            if let badgeInfo {
                let kindName = badgeInfo.primaryKind == .json ? "JSON" : "SQL"
                Button("Copy Formatted \(kindName)") {
                    copyStructured {
                        if badgeInfo.primaryKind == .json {
                            return $0.nested?.formatted ?? $0.parsed?.formattedPayload
                        }
                        return $0.parsed?.formattedPayload
                    }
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
