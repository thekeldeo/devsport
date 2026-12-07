import AppKit
import DevBarCore
import SwiftUI
import UniformTypeIdentifiers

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
        .sheet(item: $store.activeSavedProjectDraft) { _ in
            SavedProjectEditorView(store: store)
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

            HStack(spacing: 6) {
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
                .controlSize(.small)
                .help("Create a Saved Project or import mprocs.yaml")

                Spacer()

                Button {
                    store.showIgnoredConsoleItems.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: store.showIgnoredConsoleItems ? "eye" : "eye.slash")
                            .font(.caption2)
                        Text("Show Ignored")
                            .font(.caption2.weight(.medium))
                        if !store.ignoredProcessRules.isEmpty {
                            Text("\(store.ignoredProcessRules.count)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.18))
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        store.showIgnoredConsoleItems
                            ? Color.accentColor.opacity(0.18)
                            : Color.secondary.opacity(0.10)
                    )
                    .foregroundStyle(store.showIgnoredConsoleItems ? Color.accentColor : Color.secondary)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(store.ignoredProcessRules.isEmpty && !store.showIgnoredConsoleItems)
                .help("Temporarily reveal ignored processes and containers in the sidebar")
            }

            if let errorMessage = store.lastErrorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                    Text(errorMessage)
                        .font(.caption2)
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
                .padding(6)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            List(selection: $store.selectedConsoleItems) {
                let savedProjects = store.consoleSavedProjects
                let layout = store.consoleRuntimeLayout
                let queryActive = !store.consoleSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

                if !savedProjects.isEmpty {
                    Section {
                        EmptyView()
                    } header: {
                        Text("Saved Projects")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                    }

                    ForEach(savedProjects) { projection in
                        savedProjectSection(projection, queryActive: queryActive)
                    }
                }

                if !layout.projects.isEmpty {
                    Section {
                        ForEach(layout.projects) { group in
                            sidebarGroupRows(group, queryActive: queryActive)
                        }
                    } header: {
                        Text("Workspaces")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                    }
                }

                if !layout.other.isEmpty {
                    Section {
                        ForEach(layout.other) { group in
                            sidebarGroupRows(group, queryActive: queryActive)
                        }
                    } header: {
                        Text("Other")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                    }
                }
            }
            .listStyle(.sidebar)
            .onDeleteCommand {
                performDeleteKeyAction(on: store.selectedConsoleItems)
            }
        }
        .padding(.top, 8)
        .padding(.horizontal, 8)
    }

    // MARK: - Saved Projects Sidebar

    private func savedProjectSection(_ projection: SavedProjectProjection, queryActive: Bool) -> some View {
        let project = projection.project
        let isExpanded = store.effectiveExpansion(
            for: projection.groupID,
            kind: .project,
            hasMatches: !projection.processes.isEmpty,
            queryActive: queryActive
        )

        return Section {
            if isExpanded {
                if projection.processes.isEmpty {
                    Text("Drop processes here to add")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                        .dropDestination(for: ConsoleDragPayload.self) { payloads, _ in
                            handleDrop(payloads, ontoProjectID: project.id, beforeProcessID: nil)
                        } isTargeted: { isTargeted in
                            store.consoleDropTargetedProjectID = isTargeted ? project.id : (store.consoleDropTargetedProjectID == project.id ? nil : store.consoleDropTargetedProjectID)
                        }
                } else {
                    ForEach(projection.processes) { state in
                        let item = ConsoleSidebarItem.savedProcess(projectID: project.id, processID: state.process.id)
                        savedProcessSidebarRow(project: project, state: state)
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
        } header: {
            savedProjectHeader(projection, isExpanded: isExpanded)
        }
    }

    private func savedProjectHeader(_ projection: SavedProjectProjection, isExpanded: Bool) -> some View {
        let project = projection.project
        let isBusy = store.busySavedProjectIDs.contains(project.id)
        let isDropTarget = store.consoleDropTargetedProjectID == project.id

        return HStack(spacing: 6) {
            Button {
                store.toggleGroup(projection.groupID, kind: .project)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 10)

                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.caption2)
                        .foregroundStyle(.tint)

                    Text(project.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Collapse \(project.name)" : "Expand \(project.name)")

            Text("\(projection.runningCount)/\(projection.totalCount)")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(projection.runningCount > 0 ? .green : .secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Color.secondary.opacity(0.14))
                .clipShape(Capsule())

            Spacer(minLength: 4)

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
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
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
                    .help("Stop All in \(project.name)")
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(isDropTarget ? Color.accentColor.opacity(0.16) : Color.clear)
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(isDropTarget ? Color.accentColor : Color.clear, lineWidth: 1.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 5))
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
        state: SavedProjectProcessRuntimeState
    ) -> some View {
        let proc = state.process
        let displayPort = state.livePort?.displayPort ?? proc.port.map { ":\($0)" } ?? "—"
        let abbreviatedDir = FolderRuntimeGroup.abbreviateHomePath(proc.workingDirectory)
        let isDropTarget = store.consoleDropTargetedProcessID == proc.id

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle()
                    .fill(state.isRunning ? (state.isDocker ? Color.cyan : Color.green) : Color.secondary.opacity(0.45))
                    .frame(width: 7, height: 7)

                Text(proc.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                if state.isRunning {
                    if let live = state.livePort, live.source == .hostProcess {
                        Text("\(live.formattedCPU) • \(live.formattedMemory)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    badgePill("Stopped", tint: .secondary)
                }

                Spacer(minLength: 4)

                Text(displayPort)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(state.isRunning ? .blue : .secondary)
            }

            Text(abbreviatedDir.isEmpty ? proc.command : "\(proc.command) • \(abbreviatedDir)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.vertical, 2)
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

    private func flattenedGroupContext(for group: RuntimeGroup) -> FlattenedGroupContext? {
        switch group.kind {
        case .project:
            return FlattenedGroupContext(
                iconName: sidebarGroupIconName(for: .project),
                title: group.title,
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

    @ViewBuilder
    private func sidebarGroupRows(_ group: RuntimeGroup, queryActive: Bool) -> some View {
        if group.shouldFlattenInConsoleSidebar {
            let groupContext = flattenedGroupContext(for: group)
            if let container = group.containers.first {
                let item = container.target.sidebarItem
                containerSidebarRow(container, groupContext: groupContext)
                    .tag(item)
                    .contextMenu {
                        liveItemsContextMenu(for: item)
                    }
            } else if let proc = group.processes.first {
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
                    containerSidebarRow(container)
                        .padding(.leading, 14)
                        .tag(item)
                        .contextMenu {
                            liveItemsContextMenu(for: item)
                        }
                }

                ForEach(group.processes) { proc in
                    let item = ConsoleSidebarItem.hostProcess(pid: proc.pid)
                    processSidebarRow(proc)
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
            Color.accentColor.opacity(0.20)
        case .partial:
            Color.accentColor.opacity(0.10)
        case .none:
            Color.clear
        }
        let borderColor: Color = switch selectionState {
        case .all:
            Color.accentColor.opacity(0.65)
        case .partial:
            Color.accentColor.opacity(0.35)
        case .none:
            Color.clear
        }

        return HStack(spacing: 6) {
            Button {
                store.toggleGroup(group.id, kind: group.kind)
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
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
                HStack(spacing: 6) {
                    Image(systemName: sidebarGroupIconName(for: group.kind))
                        .font(.caption2)
                        .foregroundStyle(selectionState == .all ? Color.accentColor : Color.secondary)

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
                        .foregroundStyle(selectionState == .all ? Color.accentColor : Color.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(selectionState == .all ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.14))
                        .clipShape(Capsule())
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
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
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
            HStack(spacing: 6) {
                Image(systemName: "shippingbox.fill")
                    .font(.caption)
                    .foregroundStyle(item.state.lowercased() == "running" ? Color.cyan : Color.secondary)
                Text(item.serviceName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if isIgnored {
                    badgePill("Ignored", tint: .orange)
                }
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
                                .font(.system(size: 10, design: .monospaced))
                                .lineLimit(1)
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                } else {
                    Text(item.projectName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !item.publishedPorts.isEmpty {
                    Text(item.publishedPorts.map { ":\($0)" }.joined(separator: ", "))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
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
            HStack(spacing: 6) {
                Text(proc.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                if proc.isSupervised {
                    badgePill("Supervised", tint: .green)
                }

                if isIgnored {
                    badgePill("Ignored", tint: .orange)
                }

                Spacer(minLength: 4)

                Text("PID \(proc.pid)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            if let groupContext {
                HStack(spacing: 4) {
                    Image(systemName: groupContext.iconName)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Text(groupContext.title)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let branch = groupContext.branch {
                        Text(branch)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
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
        .opacity(isIgnored ? 0.6 : 1.0)
    }

    // MARK: - Detail Console

    @ViewBuilder
    private var detailView: some View {
        if store.selectedConsoleItems.count >= 2 {
            multiSelectionDetailView(items: store.selectedConsoleItems)
        } else if let target = store.selectedConsoleTarget {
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
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .foregroundStyle(.tint)
                    Text(proc.name)
                        .font(.title3.weight(.semibold))

                    badgePill(project.name, tint: .blue)
                    if let sup = state.supervisedProcess {
                        let exitSuffix = sup.exitCode.map { " (\($0))" } ?? ""
                        badgePill("\(sup.state.rawValue.capitalized)\(exitSuffix)", tint: sup.state == .failed ? .red : .secondary)
                    } else {
                        badgePill("Stopped", tint: .secondary)
                    }
                    if let port = proc.port {
                        badgePill(":\(port)", tint: .secondary)
                    }

                    Spacer()

                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Button("Start") {
                            Task { await store.startSavedProcess(proc) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(!canStart)
                    }

                    Button("Edit Project...") {
                        store.activeSavedProjectDraft = SavedProjectEditorDraft(existingProject: project)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Remove from Project", role: .destructive) {
                        store.removeSavedProcesses([.savedProcess(projectID: project.id, processID: proc.id)])
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("cmd:")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text(proc.command.isEmpty ? "(none)" : proc.command)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                    }

                    HStack(spacing: 8) {
                        Text("cwd: \(proc.workingDirectory.isEmpty ? "(none)" : proc.workingDirectory)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if !proc.workingDirectory.isEmpty {
                            Button("Finder") {
                                store.openInFinder(folderPath: proc.workingDirectory)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            Button("Editor") {
                                store.openInIDE(workspacePath: proc.workingDirectory)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            Button("Terminal") {
                                store.openInTerminal(workspacePath: proc.workingDirectory, command: nil)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
            }
            .padding(12)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            if retainedLines.isEmpty {
                ContentUnavailableView(
                    "Process Stopped",
                    systemImage: "play.circle",
                    description: Text("Click Start to launch this process under DevBar supervision and stream its output here.")
                )
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Retained Supervised Logs")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        badgePill("\(retainedLines.count) lines", tint: .secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    Divider()

                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(retainedLines.enumerated()), id: \.offset) { _, line in
                                Text(line.isEmpty ? " " : line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(10)
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                }
            }
        }
    }

    private func multiSelectionDetailView(items: Set<ConsoleSidebarItem>) -> some View {
        let summary = SelectionSummary(items: items, store: store)

        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "checklist")
                        .font(.title2)
                        .foregroundStyle(.tint)
                    Text("\(items.count) Items Selected")
                        .font(.title2.weight(.semibold))
                    Spacer()
                }

                HStack(spacing: 6) {
                    if !summary.savedEntries.isEmpty {
                        badgePill("\(summary.savedEntries.count) saved", tint: .blue)
                    }
                    if !summary.hostProcesses.isEmpty {
                        badgePill("\(summary.hostProcesses.count) live process\(summary.hostProcesses.count == 1 ? "" : "es")", tint: .green)
                    }
                    if !summary.containers.isEmpty {
                        badgePill("\(summary.containers.count) container\(summary.containers.count == 1 ? "" : "s")", tint: .cyan)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                if !summary.hostProcesses.isEmpty {
                    HStack(spacing: 8) {
                        Button {
                            store.openCreateProjectEditor(fromHostProcesses: summary.hostProcesses)
                        } label: {
                            Label("Create Project from Selection...", systemImage: "folder.badge.plus")
                        }
                        .buttonStyle(.borderedProminent)

                        if !store.savedProjects.isEmpty {
                            Menu("Add to Project") {
                                ForEach(store.savedProjects) { project in
                                    Button(project.name) {
                                        store.addHostProcesses(summary.hostProcesses, toProjectID: project.id)
                                    }
                                }
                            }
                            .menuStyle(.borderedButton)
                            .fixedSize()
                        }
                    }
                }

                HStack(spacing: 8) {
                    if !summary.stoppedSavedRefs.isEmpty {
                        Button("Start") {
                            Task { await store.startSavedProcesses(summary.stoppedSavedRefs) }
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    if !summary.runningSavedRefs.isEmpty {
                        Button("Stop") {
                            Task { await store.stopSavedProcesses(summary.runningSavedRefs) }
                        }
                        .buttonStyle(.bordered)
                    }

                    if !summary.terminableHostPIDs.isEmpty {
                        Button("Terminate", role: .destructive) {
                            Task { await store.terminateHostProcesses(summary.terminableHostPIDs) }
                        }
                        .buttonStyle(.bordered)
                    }

                    if !summary.savedRefs.isEmpty {
                        if store.savedProjects.count > 1 {
                            Menu("Move to Project") {
                                ForEach(store.savedProjects) { project in
                                    Button(project.name) {
                                        store.moveSavedProcesses(items, toProjectID: project.id)
                                    }
                                }
                            }
                            .menuStyle(.borderedButton)
                            .fixedSize()
                        }

                        Button("Remove from Project", role: .destructive) {
                            store.removeSavedProcesses(items)
                        }
                        .buttonStyle(.bordered)
                    }

                    if summary.hasIgnorableLiveItems {
                        Button("Ignore") {
                            store.ignoreConsoleItems(items)
                        }
                        .buttonStyle(.bordered)
                    }

                    if summary.hasIgnoredLiveItems {
                        Button("Un-ignore") {
                            store.unignoreConsoleItems(items)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

            Divider()

            List {
                ForEach(summary.savedEntries, id: \.item) { entry in
                    HStack(spacing: 8) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .foregroundStyle(.tint)
                        Text(entry.process.name)
                            .font(.subheadline.weight(.medium))
                        Text(entry.project.name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(entry.isRunning ? "Running" : "Stopped")
                            .font(.caption2)
                            .foregroundStyle(entry.isRunning ? .green : .secondary)
                    }
                }
                ForEach(summary.hostProcesses) { proc in
                    HStack(spacing: 8) {
                        Image(systemName: "terminal")
                            .foregroundStyle(.green)
                        Text(proc.name)
                            .font(.subheadline.weight(.medium))
                        Text("PID \(proc.pid)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let dir = proc.workingDirectory, !dir.isEmpty {
                            Text(FolderRuntimeGroup.abbreviateHomePath(dir))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
                ForEach(summary.containers) { container in
                    HStack(spacing: 8) {
                        Image(systemName: "shippingbox.fill")
                            .foregroundStyle(.cyan)
                        Text("\(container.projectName) / \(container.serviceName)")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text(container.state)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

    // MARK: - Selection, Drag & Drop, Context Menus, and Import/Export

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
            exportMprocsYAML(for: project)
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
