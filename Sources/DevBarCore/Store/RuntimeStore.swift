import Darwin
import Foundation
import Observation

public enum ConsoleProcessScope: String, CaseIterable, Equatable, Hashable, Sendable {
    case all
    case user
    case portsAndContainers

    public var displayName: String {
        switch self {
        case .all: return "All"
        case .user: return "User"
        case .portsAndContainers: return "Ports & Docker"
        }
    }
}

public enum ConsoleSortOrder: String, CaseIterable, Equatable, Hashable, Sendable {
    case cpu
    case memory
    case name
    case pid

    public var displayName: String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return "Memory"
        case .name: return "Name"
        case .pid: return "PID"
        }
    }
}

public enum LogSourceFilter: Equatable, Hashable, Sendable {
    case all
    case specific(LogSourceKind)

    public var displayName: String {
        switch self {
        case .all: return "All Sources"
        case let .specific(kind): return kind.displayName
        }
    }
}

public struct ConsoleSidebarContainerItem: Equatable, Hashable, Identifiable, Sendable {
    public var id: String { containerID }
    public var containerID: String
    public var projectName: String
    public var serviceName: String
    public var state: String
    public var publishedPorts: [UInt16]
    public var workingDirectory: String

    public var target: ConsoleTarget {
        .container(containerID: containerID, projectName: projectName, serviceName: serviceName)
    }

    public init(
        containerID: String,
        projectName: String,
        serviceName: String,
        state: String,
        publishedPorts: [UInt16] = [],
        workingDirectory: String
    ) {
        self.containerID = containerID
        self.projectName = projectName
        self.serviceName = serviceName
        self.state = state
        self.publishedPorts = publishedPorts.sorted()
        self.workingDirectory = workingDirectory
    }
}

public struct RelaunchCandidate: Equatable, Sendable {
    public var command: String
    public var workingDirectory: String
    public var port: UInt16?
    public var matchingPort: ListeningPort?

    public init(
        command: String,
        workingDirectory: String,
        port: UInt16? = nil,
        matchingPort: ListeningPort? = nil
    ) {
        self.command = command
        self.workingDirectory = workingDirectory
        self.port = port
        self.matchingPort = matchingPort
    }
}

public struct WorkspaceRuntimeGroup: Equatable, Identifiable, Sendable {
    public var id: String { worktree.id }
    public var repo: WorkspaceRepo
    public var worktree: WorktreeEntry
    public var ports: [ListeningPort]
    public var composeStacks: [ComposeStack]

    public init(
        repo: WorkspaceRepo,
        worktree: WorktreeEntry,
        ports: [ListeningPort],
        composeStacks: [ComposeStack]
    ) {
        self.repo = repo
        self.worktree = worktree
        self.ports = ports
        self.composeStacks = composeStacks
    }
}

public struct FolderRuntimeGroup: Equatable, Identifiable, Sendable {
    public var id: String { folderPath }
    public var folderName: String
    public var folderPath: String
    public var displayPath: String
    public var repo: WorkspaceRepo?
    public var worktree: WorktreeEntry?
    public var ports: [ListeningPort]
    public var composeStacks: [ComposeStack]

    public init(
        folderName: String? = nil,
        folderPath: String,
        displayPath: String? = nil,
        repo: WorkspaceRepo? = nil,
        worktree: WorktreeEntry? = nil,
        ports: [ListeningPort] = [],
        composeStacks: [ComposeStack] = []
    ) {
        let canonical = CanonicalPath.resolve(folderPath)
        self.folderPath = canonical
        self.folderName = folderName ?? URL(fileURLWithPath: canonical).lastPathComponent
        self.displayPath = displayPath ?? Self.abbreviateHomePath(canonical)
        self.repo = repo
        self.worktree = worktree
        self.ports = ports
        self.composeStacks = composeStacks
    }

    public static func abbreviateHomePath(
        _ path: String,
        homeDirectory: String = NSHomeDirectory()
    ) -> String {
        let canonicalPath = CanonicalPath.resolve(path)
        let canonicalHome = CanonicalPath.resolve(homeDirectory)
        guard !canonicalHome.isEmpty, canonicalHome != "/" else {
            return canonicalPath
        }
        if canonicalPath == canonicalHome {
            return "~"
        }
        if canonicalPath.hasPrefix(canonicalHome + "/") {
            return "~/" + String(canonicalPath.dropFirst(canonicalHome.count + 1))
        }
        return canonicalPath
    }
}

@Observable
@MainActor
public final class RuntimeStore {
    public static let defaultOpenPollInterval: TimeInterval = 2.0
    public static let defaultClosedPollInterval: TimeInterval = 15.0

    public let openPollInterval: TimeInterval
    public let closedPollInterval: TimeInterval

    public private(set) var isRunning: Bool = false
    public private(set) var isPopoverOpen: Bool = false
    public private(set) var isConsoleWindowOpen: Bool = false
    public private(set) var currentPollInterval: TimeInterval
    public private(set) var refreshCount: Int = 0

    public private(set) var repositories: [WorkspaceRepo] = []
    public private(set) var hostPorts: [ListeningPort] = []
    public private(set) var composePorts: [ListeningPort] = []
    public private(set) var activeComposeStacks: [ComposeStack] = []
    public private(set) var supervisedProcesses: [SupervisedProcess] = []
    public private(set) var allProcesses: [SystemProcess] = []
    public private(set) var isDockerDaemonOnline: Bool = true
    public private(set) var busyStackIDs: Set<String> = []
    public private(set) var busyPortIDs: Set<String> = []
    public var lastErrorMessage: String?
    public var searchQuery: String = ""
    public var activeLogProcessID: String?
    public var popoverContentHeight: Double = 0

    // MARK: - Console State

    public var selectedConsoleTarget: ConsoleTarget? {
        didSet {
            if selectedConsoleTarget != oldValue {
                handleConsoleTargetChanged(selectedConsoleTarget)
            }
        }
    }
    public var consoleScope: ConsoleProcessScope = .all
    public var consoleSearchQuery: String = ""
    public var consoleSortOrder: ConsoleSortOrder = .cpu

    public private(set) var logSession: ProcessLogSessionSnapshot = ProcessLogSessionSnapshot()
    public var logSearchQuery: String = ""
    public var logSourceFilter: LogSourceFilter = .all
    public var minimumLogSeverity: LogSeverity = .debug
    public var isLogTailPaused: Bool = false

    public var onOpenConsoleWindow: (@MainActor () -> Void)?

    public private(set) var preferences: AppPreferences
    public private(set) var installedTools: [ExternalToolApp] = []

    public let preferencesStore: any PreferencesPersisting
    public let repoIndex: WorkspaceRepoIndex
    public let portProbe: any PortProbing
    public let supervisor: ProcessSupervisor
    public let composeService: DockerComposeService
    public let processLogService: ProcessLogService
    public let toolLauncher: any ExternalToolLaunching
    public let loginItemManager: any LoginItemManaging
    private let currentUIDProvider: @Sendable () -> UInt32

    private var pollLoopTask: Task<Void, Never>?
    private var logTargetTask: Task<Void, Never>?
    private var logServiceCallbackConfigured = false
    private var supervisorCallbackConfigured = false

    public init(
        preferencesStore: any PreferencesPersisting = PreferencesStore(),
        repoIndex: WorkspaceRepoIndex = WorkspaceRepoIndex(),
        portProbe: any PortProbing = PortProbe(),
        supervisor: ProcessSupervisor? = nil,
        composeService: DockerComposeService? = nil,
        processLogService: ProcessLogService? = nil,
        toolLauncher: any ExternalToolLaunching = ExternalToolService(),
        loginItemManager: any LoginItemManaging = SystemLoginItemManager(),
        currentUIDProvider: @escaping @Sendable () -> UInt32 = { getuid() },
        openPollInterval: TimeInterval = RuntimeStore.defaultOpenPollInterval,
        closedPollInterval: TimeInterval = RuntimeStore.defaultClosedPollInterval
    ) {
        self.preferencesStore = preferencesStore
        self.repoIndex = repoIndex
        self.portProbe = portProbe
        let resolvedSupervisor = supervisor ?? ProcessSupervisor(portProbe: portProbe)
        self.supervisor = resolvedSupervisor
        self.composeService = composeService ?? DockerComposeService(
            repositoriesProvider: { [repoIndex] in
                await repoIndex.allRepositories()
            }
        )
        self.processLogService = processLogService ?? ProcessLogService(
            portProbe: portProbe,
            supervisor: resolvedSupervisor
        )
        self.toolLauncher = toolLauncher
        self.loginItemManager = loginItemManager
        self.currentUIDProvider = currentUIDProvider
        self.openPollInterval = max(0.05, openPollInterval)
        self.closedPollInterval = max(0.10, closedPollInterval)
        self.currentPollInterval = max(0.10, closedPollInterval)
        self.preferences = preferencesStore.load()
        self.installedTools = toolLauncher.discoverInstalledTools()
    }

    // MARK: - Lifecycle & Adaptive Polling

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        currentPollInterval = isActiveUI ? openPollInterval : closedPollInterval

        let roots = preferences.watchedWorkspaceRoots
        let indexRef = self.repoIndex
        Task { [weak self] in
            guard let self else { return }
            await self.ensureLogServiceCallbackConfigured()
            await self.ensureSupervisorCallbackConfigured()
            await self.repoIndex.setOnChange { [weak self] updatedRepos in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.repositories = updatedRepos
                    _ = await self.composeService.refreshSnapshot()
                }
            }
            await self.composeService.setRepositoriesProvider {
                await indexRef.allRepositories()
            }
            await self.composeService.setOnUpdate { [weak self] update in
                Task { @MainActor [weak self] in
                    await self?.applyComposeSnapshot(
                        stacks: update.stacks,
                        ports: update.ports,
                        daemonOnline: update.isDaemonOnline
                    )
                }
            }
            await self.repoIndex.configureWatchedRoots(roots)
            self.repositories = await self.repoIndex.allRepositories()
            await self.composeService.startMonitoring()
            await self.refreshNow()
        }

        reschedulePollLoop()
    }

    public func stop() {
        isRunning = false
        pollLoopTask?.cancel()
        pollLoopTask = nil
        logTargetTask?.cancel()
        logTargetTask = nil
        Task { [repoIndex, composeService, processLogService] in
            await repoIndex.stopWatching()
            await composeService.stopMonitoring()
            await processLogService.stop()
        }
    }

    private var isActiveUI: Bool {
        isPopoverOpen || isConsoleWindowOpen
    }

    public func setPopoverOpen(_ isOpen: Bool) {
        let wasActive = isActiveUI
        isPopoverOpen = isOpen
        updatePollingAfterUIVisibilityChange(wasActive: wasActive, becameOpenNow: isOpen)
    }

    public func setConsoleWindowOpen(_ isOpen: Bool) {
        let wasActive = isActiveUI
        let wasConsoleOpen = isConsoleWindowOpen
        isConsoleWindowOpen = isOpen
        updatePollingAfterUIVisibilityChange(wasActive: wasActive, becameOpenNow: isOpen && !wasConsoleOpen)

        if isOpen && !wasConsoleOpen {
            if let target = selectedConsoleTarget, logSession.target != target || !logSession.isStreaming {
                handleConsoleTargetChanged(target)
            }
        } else if !isOpen && wasConsoleOpen {
            logTargetTask?.cancel()
            logTargetTask = nil
            Task { [processLogService] in
                await processLogService.stop()
            }
        }
    }

    private func updatePollingAfterUIVisibilityChange(wasActive: Bool, becameOpenNow: Bool) {
        let nowActive = isActiveUI
        let nextInterval = nowActive ? openPollInterval : closedPollInterval
        let intervalChanged = (currentPollInterval != nextInterval)
        currentPollInterval = nextInterval

        if isRunning && intervalChanged {
            reschedulePollLoop()
        }
        if isRunning && becameOpenNow {
            Task { [weak self] in
                await self?.refreshNow()
            }
        }
        _ = wasActive
    }

    public func refreshNow() async {
        let probe = self.portProbe
        let prefsSnapshot = self.preferences
        let composeAttributedPorts = Set(composePorts.map(\.port))
        let includeAllProcesses = self.isConsoleWindowOpen

        let (rawSamples, rawAllProcesses) = await Task.detached(priority: .utility) {
            let listeners = probe.scanListeners()
            let allProcs = includeAllProcesses ? probe.scanAllProcesses() : []
            return (listeners, allProcs)
        }.value

        var resolvedPorts: [ListeningPort] = []
        var activeWorktreeCandidatePaths = Set<String>()
        var portsByPID: [Int32: [UInt16]] = [:]

        for sample in rawSamples {
            portsByPID[sample.process.pid, default: []].append(sample.port)

            // Suppress duplicate VM proxy host socket when Compose already attributes this published port
            if composeAttributedPorts.contains(sample.port),
               PortClassifier.isContainerRuntimeProxy(sample.process) {
                continue
            }

            let root = ProcessTreeResolver.resolveRoot(for: sample.process) { pid in
                probe.inspectProcess(pid: pid)
            }
            let candidatePath = root.workingDirectory ?? sample.process.workingDirectory
            if let candidatePath {
                activeWorktreeCandidatePaths.insert(candidatePath)
            }
            let match = await repoIndex.resolveWorkspace(forWorkingDirectory: candidatePath)
            let portModel = PortClassifier.buildListeningPort(
                from: sample,
                root: root,
                workspaceMatch: match,
                preferences: prefsSnapshot
            )
            resolvedPorts.append(portModel)
        }

        if includeAllProcesses {
            let activeSupervisedPIDs = Set(
                supervisedProcesses
                    .filter { $0.state == .running || $0.state == .starting }
                    .compactMap(\.pid)
            )
            self.allProcesses = rawAllProcesses.map { sample in
                let info = sample.process
                return SystemProcess(
                    pid: info.pid,
                    ppid: info.ppid,
                    pgid: info.pgid,
                    uid: info.uid,
                    name: info.name,
                    executablePath: info.executablePath,
                    commandLine: info.commandLine,
                    workingDirectory: info.workingDirectory,
                    cpuPercent: sample.cpuPercent,
                    memoryBytes: info.memoryBytes,
                    listeningPorts: portsByPID[info.pid] ?? [],
                    isSupervised: activeSupervisedPIDs.contains(info.pid)
                )
            }
        }

        for stack in activeComposeStacks {
            activeWorktreeCandidatePaths.insert(stack.workingDirectory)
        }

        await repoIndex.pruneDynamicWorkspaces(activePaths: activeWorktreeCandidatePaths)
        self.repositories = await repoIndex.allRepositories()
        self.hostPorts = resolvedPorts
        self.refreshCount += 1
    }

    // MARK: - Compose Snapshot Integration Point

    public func applyComposeSnapshot(
        stacks: [ComposeStack],
        ports: [ListeningPort],
        daemonOnline: Bool
    ) async {
        self.activeComposeStacks = stacks
        self.composePorts = ports
        self.isDockerDaemonOnline = daemonOnline
        await refreshNow()
    }

    public func performComposeAction(_ action: ComposeAction, on stack: ComposeStack) async {
        busyStackIDs.insert(stack.id)
        defer { busyStackIDs.remove(stack.id) }
        do {
            try await composeService.performAction(action, on: stack)
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Preferences Mutation

    public var availableIDEs: [ExternalToolApp] {
        installedTools.filter { $0.kind == .ide }
    }

    public var availableTerminals: [ExternalToolApp] {
        installedTools.filter { $0.kind == .terminal }
    }

    public var selectedIDE: ExternalToolApp? {
        ExternalToolService.selectPreferredTool(
            kind: .ide,
            preferredBundleID: preferences.preferredIDEBundleID,
            installed: installedTools
        )
    }

    public var selectedTerminal: ExternalToolApp? {
        ExternalToolService.selectPreferredTool(
            kind: .terminal,
            preferredBundleID: preferences.preferredTerminalBundleID,
            installed: installedTools
        )
    }

    public func refreshInstalledTools() {
        installedTools = toolLauncher.discoverInstalledTools()
    }

    public func openInFinder(folderPath: String) {
        do {
            try toolLauncher.revealInFinder(directoryPath: folderPath)
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func openInIDE(workspacePath: String) {
        guard let ide = selectedIDE else {
            lastErrorMessage = "No supported IDE found in /Applications."
            return
        }
        do {
            try toolLauncher.openWorkspace(directoryPath: workspacePath, with: ide, command: nil)
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func openInTerminal(workspacePath: String, command: String? = nil) {
        guard let terminal = selectedTerminal else {
            lastErrorMessage = "No Terminal application found."
            return
        }
        do {
            try toolLauncher.openWorkspace(directoryPath: workspacePath, with: terminal, command: command)
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try loginItemManager.setEnabled(enabled)
            updatePreferences { $0.launchAtLogin = enabled }
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func updatePreferences(_ transform: (inout AppPreferences) -> Void) {
        var next = preferences
        let oldRoots = next.watchedWorkspaceRoots
        transform(&next)
        preferences = next
        do {
            try preferencesStore.save(next)
        } catch {
            lastErrorMessage = error.localizedDescription
        }

        let newRoots = next.watchedWorkspaceRoots
        Task { [weak self] in
            guard let self else { return }
            if oldRoots != newRoots {
                await self.repoIndex.configureWatchedRoots(newRoots)
                self.repositories = await self.repoIndex.allRepositories()
            }
            await self.refreshNow()
        }
    }

    // MARK: - Host Port Actions

    public func killPort(_ port: ListeningPort) async {
        busyPortIDs.insert(port.id)
        defer { busyPortIDs.remove(port.id) }
        _ = await supervisor.terminate(port: port)
        await refreshNow()
    }

    public func restartPort(_ port: ListeningPort) async {
        busyPortIDs.insert(port.id)
        defer { busyPortIDs.remove(port.id) }
        let overrideCmd = port.workspaceID.flatMap { preferences.restartCommand(forWorkspace: $0) }
        do {
            _ = try await supervisor.restart(port: port, commandOverride: overrideCmd)
            try? await Task.sleep(nanoseconds: 250_000_000)
            await refreshNow()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func supervisedLog(for port: ListeningPort) -> SupervisedProcess? {
        let cwd = port.workspaceID ?? port.rootWorkingDirectory ?? port.workingDirectory
        if let cwd {
            let norm = CanonicalPath.resolve(cwd)
            if let exact = supervisedProcesses.first(where: {
                $0.port == port.port && CanonicalPath.resolve($0.workspacePath) == norm
            }) {
                return exact
            }
        }
        return supervisedProcesses.first { $0.port == port.port }
    }

    // MARK: - Presentation Projections

    public var allCombinedPorts: [ListeningPort] {
        (hostPorts + composePorts).sorted {
            if $0.tier != $1.tier { return $0.tier < $1.tier }
            if $0.port != $1.port { return $0.port < $1.port }
            return $0.pid < $1.pid
        }
    }

    public var workspaceGroups: [WorkspaceRuntimeGroup] {
        let allStacks = mergedComposeStacks()
        let tier1Ports = allCombinedPorts.filter { $0.tier == .workspaceOwned }
        var groups: [WorkspaceRuntimeGroup] = []

        for repo in repositories {
            for worktree in repo.worktrees {
                let wtPorts = tier1Ports.filter { $0.workspaceID == worktree.id }
                let wtStacks = allStacks.filter { $0.workspaceID == worktree.id }
                if !wtPorts.isEmpty || !wtStacks.isEmpty {
                    groups.append(
                        WorkspaceRuntimeGroup(
                            repo: repo,
                            worktree: worktree,
                            ports: wtPorts,
                            composeStacks: wtStacks
                        )
                    )
                }
            }
        }
        return groups
    }

    public var folderGroups: [FolderRuntimeGroup] {
        buildFolderGrouping().groups
    }

    public var backgroundServicePorts: [ListeningPort] {
        buildFolderGrouping().backgroundPorts
    }

    public var runtimeLayout: (projects: [RuntimeGroup], other: [RuntimeGroup]) {
        buildRuntimeLayout(
            processes: sortConsoleProcesses(allProcesses),
            containers: allConsoleContainers,
            includePorts: true
        )
    }

    public var menuBarRuntimeLayout: (projects: [RuntimeGroup], other: [RuntimeGroup]) {
        let base = runtimeLayout
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let projects: [RuntimeGroup] = base.projects.compactMap { group in
            var filtered = group
            if !trimmed.isEmpty {
                let headerMatches = group.title.lowercased().contains(trimmed)
                    || (group.folder?.folderPath.lowercased().contains(trimmed) ?? false)
                    || (group.folder?.displayPath.lowercased().contains(trimmed) ?? false)
                    || (group.folder?.repo?.name.lowercased().contains(trimmed) ?? false)
                    || (group.folder?.worktree?.branch.lowercased().contains(trimmed) ?? false)
                if !headerMatches {
                    filtered.ports = group.ports.filter { Self.port($0, matchesQuery: trimmed) }
                    filtered.composeStacks = group.composeStacks.filter {
                        $0.projectName.lowercased().contains(trimmed)
                    }
                }
            }
            guard !filtered.ports.isEmpty || !filtered.composeStacks.isEmpty else {
                return nil
            }
            return filtered
        }

        let other: [RuntimeGroup] = base.other.compactMap { group in
            var filtered = group
            if !trimmed.isEmpty {
                let headerMatches = group.title.lowercased().contains(trimmed)
                if !headerMatches {
                    filtered.ports = group.ports.filter { Self.port($0, matchesQuery: trimmed) }
                }
            }
            guard !filtered.ports.isEmpty else {
                return nil
            }
            return filtered
        }

        return (projects: projects, other: other)
    }

    public var consoleRuntimeLayout: (projects: [RuntimeGroup], other: [RuntimeGroup]) {
        let scoped = sortConsoleProcesses(scopedConsoleProcesses())
        let base = buildRuntimeLayout(
            processes: scoped,
            containers: allConsoleContainers,
            includePorts: false
        )
        let trimmed = consoleSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        func filterGroup(_ group: RuntimeGroup) -> RuntimeGroup? {
            var filtered = group
            if !trimmed.isEmpty {
                filtered.processes = group.processes.filter { Self.process($0, matchesQuery: trimmed) }
                filtered.containers = group.containers.filter { Self.container($0, matchesQuery: trimmed) }
            }
            guard !filtered.processes.isEmpty || !filtered.containers.isEmpty else {
                return nil
            }
            return filtered
        }

        return (
            projects: base.projects.compactMap(filterGroup),
            other: base.other.compactMap(filterGroup)
        )
    }

    // MARK: - Group Expansion State

    public nonisolated static func defaultExpansion(for kind: RuntimeGroupKind) -> Bool {
        switch kind {
        case .project:
            return true
        case .app, .compose:
            return false
        }
    }

    public func isGroupExpanded(_ id: RuntimeGroupID, kind: RuntimeGroupKind) -> Bool {
        preferences.groupExpansionOverrides[id.rawValue] ?? Self.defaultExpansion(for: kind)
    }

    public func setGroupExpanded(_ id: RuntimeGroupID, _ expanded: Bool) {
        let defaultState = Self.defaultExpansion(for: id.inferredKind)
        updatePreferences { prefs in
            if expanded == defaultState {
                prefs.groupExpansionOverrides.removeValue(forKey: id.rawValue)
            } else {
                prefs.groupExpansionOverrides[id.rawValue] = expanded
            }
        }
    }

    public func toggleGroup(_ id: RuntimeGroupID, kind: RuntimeGroupKind) {
        let current = isGroupExpanded(id, kind: kind)
        setGroupExpanded(id, !current)
    }

    public func effectiveExpansion(
        for id: RuntimeGroupID,
        kind: RuntimeGroupKind,
        hasMatches: Bool,
        queryActive: Bool
    ) -> Bool {
        if queryActive && hasMatches {
            return true
        }
        return isGroupExpanded(id, kind: kind)
    }

    public var unattachedDevPorts: [ListeningPort] {
        allCombinedPorts.filter { $0.tier == .unattachedDev }
    }

    private nonisolated static let excludedSystemFolderPrefixes: [String] = [
        "/System",
        "/Library",
        "/usr",
        "/bin",
        "/sbin",
        "/var",
        "/private/var",
        "/opt/homebrew/var",
        "/usr/local/var",
        "/etc",
        "/private/etc"
    ]

    public nonisolated static func isProjectFolderPath(
        _ rawPath: String?,
        temporaryDirectory: String = FileManager.default.temporaryDirectory.path
    ) -> Bool {
        guard let rawPath else { return false }
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let resolved = CanonicalPath.resolve(trimmed)
        if resolved == "/" {
            return false
        }

        let resolvedTemp = CanonicalPath.resolve(temporaryDirectory)
        if !resolvedTemp.isEmpty,
           resolvedTemp != "/",
           resolved.hasPrefix(resolvedTemp + "/") {
            return true
        }

        for prefix in excludedSystemFolderPrefixes {
            if resolved == prefix || resolved.hasPrefix(prefix + "/") {
                return false
            }
        }

        return true
    }

    private struct FolderBucket {
        let folderPath: String
        var repo: WorkspaceRepo?
        var worktree: WorktreeEntry?
        var ports: [ListeningPort] = []
        var composeStacks: [ComposeStack] = []
    }

    private func buildFolderGrouping() -> (groups: [FolderRuntimeGroup], backgroundPorts: [ListeningPort]) {
        var worktreeLookup: [String: (repo: WorkspaceRepo, worktree: WorktreeEntry)] = [:]
        for repo in repositories {
            for worktree in repo.worktrees {
                worktreeLookup[worktree.id] = (repo, worktree)
                worktreeLookup[CanonicalPath.resolve(worktree.path)] = (repo, worktree)
            }
        }

        var buckets: [String: FolderBucket] = [:]

        func ensureWorktreeBucket(repo: WorkspaceRepo, worktree: WorktreeEntry) -> String {
            let key = CanonicalPath.resolve(worktree.path)
            if buckets[key] == nil {
                buckets[key] = FolderBucket(folderPath: key, repo: repo, worktree: worktree)
            } else if buckets[key]?.worktree == nil {
                buckets[key]?.repo = repo
                buckets[key]?.worktree = worktree
            }
            return key
        }

        func ensureFolderBucket(path: String) -> String {
            let key = CanonicalPath.resolve(path)
            if buckets[key] == nil {
                buckets[key] = FolderBucket(folderPath: key)
            }
            return key
        }

        for stack in mergedComposeStacks() {
            if let wsID = stack.workspaceID, let match = worktreeLookup[wsID] {
                let key = ensureWorktreeBucket(repo: match.repo, worktree: match.worktree)
                buckets[key]?.composeStacks.append(stack)
            } else if let match = worktreeLookup[CanonicalPath.resolve(stack.workingDirectory)] {
                let key = ensureWorktreeBucket(repo: match.repo, worktree: match.worktree)
                buckets[key]?.composeStacks.append(stack)
            } else if Self.isProjectFolderPath(stack.workingDirectory) {
                let key = ensureFolderBucket(path: stack.workingDirectory)
                buckets[key]?.composeStacks.append(stack)
            }
        }

        var backgroundPorts: [ListeningPort] = []
        let devPorts = allCombinedPorts.filter { $0.tier != .systemNoise }

        for port in devPorts {
            if let wsID = port.workspaceID, let match = worktreeLookup[wsID] {
                let key = ensureWorktreeBucket(repo: match.repo, worktree: match.worktree)
                buckets[key]?.ports.append(port)
                continue
            }

            let candidateDir = port.rootWorkingDirectory ?? port.workingDirectory
            if Self.isProjectFolderPath(candidateDir), let candidateDir {
                let key = ensureFolderBucket(path: candidateDir)
                buckets[key]?.ports.append(port)
            } else {
                backgroundPorts.append(port)
            }
        }

        let groups = buckets.values
            .filter { !$0.ports.isEmpty || !$0.composeStacks.isEmpty }
            .map { bucket in
                FolderRuntimeGroup(
                    folderPath: bucket.folderPath,
                    repo: bucket.repo,
                    worktree: bucket.worktree,
                    ports: bucket.ports,
                    composeStacks: bucket.composeStacks
                )
            }
            .sorted {
                let nameOrder = $0.folderName.localizedCaseInsensitiveCompare($1.folderName)
                if nameOrder != .orderedSame {
                    return nameOrder == .orderedAscending
                }
                return $0.folderPath.localizedCaseInsensitiveCompare($1.folderPath) == .orderedAscending
            }

        return (groups, backgroundPorts)
    }

    private func buildRuntimeLayout(
        processes: [SystemProcess],
        containers: [ConsoleSidebarContainerItem],
        includePorts: Bool
    ) -> (projects: [RuntimeGroup], other: [RuntimeGroup]) {
        let grouping = buildFolderGrouping()
        var projectGroups: [RuntimeGroup] = grouping.groups.map { folder in
            RuntimeGroup(
                id: .project(folderPath: folder.folderPath),
                kind: .project,
                title: folder.folderName,
                subtitle: folder.displayPath,
                folder: folder,
                ports: includePorts ? folder.ports : [],
                composeStacks: includePorts ? folder.composeStacks : []
            )
        }

        let projectPathsByLengthDesc: [(index: Int, path: String)] = projectGroups
            .enumerated()
            .compactMap { idx, group in
                guard let path = group.folder?.folderPath else { return nil }
                return (idx, path)
            }
            .sorted { $0.path.count > $1.path.count }

        var projectIndexByPortPID: [Int32: Int] = [:]
        for (idx, folder) in grouping.groups.enumerated() {
            for port in folder.ports where port.source == .hostProcess && port.pid > 0 {
                projectIndexByPortPID[port.pid] = idx
            }
        }

        func matchProjectIndex(workingDirectory: String?, pid: Int32? = nil) -> Int? {
            if let raw = workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                let canonical = CanonicalPath.resolve(raw)
                for (index, folderPath) in projectPathsByLengthDesc {
                    if canonical == folderPath || canonical.hasPrefix(folderPath + "/") {
                        return index
                    }
                }
            }
            if let pid, pid > 0, let idx = projectIndexByPortPID[pid] {
                return idx
            }
            return nil
        }

        var processesByPID: [Int32: SystemProcess] = [:]
        for proc in allProcesses {
            processesByPID[proc.pid] = proc
        }

        var otherBuckets: [RuntimeGroupID: RuntimeGroup] = [:]

        func ensureOtherBucket(
            id: RuntimeGroupID,
            kind: RuntimeGroupKind,
            title: String,
            subtitle: String? = nil
        ) {
            if otherBuckets[id] == nil {
                otherBuckets[id] = RuntimeGroup(
                    id: id,
                    kind: kind,
                    title: title,
                    subtitle: subtitle
                )
            }
        }

        if includePorts {
            for port in grouping.backgroundPorts + systemNoisePorts {
                if port.source == .composeService,
                   let projectName = port.composeProjectName,
                   !projectName.isEmpty {
                    let id = RuntimeGroupID.compose(projectName: projectName)
                    ensureOtherBucket(id: id, kind: .compose, title: projectName)
                    otherBuckets[id]?.ports.append(port)
                } else {
                    let proc = processesByPID[port.pid]
                    let execPath = proc?.executablePath ?? port.executablePath
                    let procName = proc?.name ?? port.processName
                    let identity = AppIdentity.resolve(executablePath: execPath, processName: procName)
                    ensureOtherBucket(
                        id: identity.groupID,
                        kind: .app,
                        title: identity.displayName,
                        subtitle: identity.bundlePath
                    )
                    otherBuckets[identity.groupID]?.ports.append(port)
                }
            }
        }

        for proc in processes {
            if let idx = matchProjectIndex(workingDirectory: proc.workingDirectory, pid: proc.pid) {
                projectGroups[idx].processes.append(proc)
            } else {
                let identity = AppIdentity.resolve(executablePath: proc.executablePath, processName: proc.name)
                ensureOtherBucket(
                    id: identity.groupID,
                    kind: .app,
                    title: identity.displayName,
                    subtitle: identity.bundlePath
                )
                otherBuckets[identity.groupID]?.processes.append(proc)
            }
        }

        for container in containers {
            if let idx = matchProjectIndex(workingDirectory: container.workingDirectory) {
                projectGroups[idx].containers.append(container)
            } else {
                let id = RuntimeGroupID.compose(projectName: container.projectName)
                ensureOtherBucket(id: id, kind: .compose, title: container.projectName)
                otherBuckets[id]?.containers.append(container)
            }
        }

        let otherGroups = otherBuckets.values.sorted { lhs, rhs in
            let titleCmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if titleCmp != .orderedSame {
                return titleCmp == .orderedAscending
            }
            return lhs.id.rawValue.localizedCaseInsensitiveCompare(rhs.id.rawValue) == .orderedAscending
        }

        return (projects: projectGroups, other: otherGroups)
    }

    public var systemNoisePorts: [ListeningPort] {
        allCombinedPorts.filter { $0.tier == .systemNoise }
    }

    public var activeDevPortCount: Int {
        allCombinedPorts.filter { $0.tier != .systemNoise }.count
    }

    public var runningStackCount: Int {
        activeComposeStacks.filter { $0.status == .running || $0.status == .partial }.count
    }

    public func mergedComposeStacks() -> [ComposeStack] {
        var resultByDir: [String: ComposeStack] = [:]
        for active in activeComposeStacks {
            resultByDir[CanonicalPath.resolve(active.workingDirectory)] = active
        }

        for repo in repositories {
            for wt in repo.worktrees {
                guard let firstManifest = wt.composeManifestPaths.first else { continue }
                let dir = CanonicalPath.resolve(wt.path)
                if var existing = resultByDir[dir] {
                    if existing.manifestPath == nil {
                        existing.manifestPath = firstManifest
                    }
                    if existing.workspaceID == nil {
                        existing.workspaceID = wt.id
                        existing.repoID = repo.id
                    }
                    resultByDir[dir] = existing
                } else {
                    let status: ComposeStack.Status = isDockerDaemonOnline ? .stopped : .daemonOffline
                    let projectName = URL(fileURLWithPath: dir).lastPathComponent.lowercased()
                    resultByDir[dir] = ComposeStack(
                        projectName: projectName,
                        workingDirectory: dir,
                        manifestPath: firstManifest,
                        workspaceID: wt.id,
                        repoID: repo.id,
                        status: status,
                        services: []
                    )
                }
            }
        }

        return resultByDir.values.sorted {
            $0.projectName.localizedCaseInsensitiveCompare($1.projectName) == .orderedAscending
        }
    }

    // MARK: - Console Window Actions & Projections

    public func openConsoleWindow() {
        onOpenConsoleWindow?()
    }

    public func selectConsoleTarget(_ target: ConsoleTarget?) {
        if let target {
            expandGroup(containing: target)
        }
        selectedConsoleTarget = target
    }

    public func openConsole(for target: ConsoleTarget) {
        expandGroup(containing: target)
        selectedConsoleTarget = target
        onOpenConsoleWindow?()
    }

    private func expandGroup(containing target: ConsoleTarget) {
        let layout = runtimeLayout
        let allGroups = layout.projects + layout.other

        let containingGroup: RuntimeGroup?
        switch target {
        case let .hostProcess(pid):
            if let match = allGroups.first(where: { group in
                group.processes.contains(where: { $0.pid == pid })
                    || group.ports.contains(where: { $0.source == .hostProcess && $0.pid == pid })
            }) {
                containingGroup = match
            } else if let supervised = supervisedProcesses.first(where: { $0.pid == pid }) {
                let normWorkspace = CanonicalPath.resolve(supervised.workspacePath)
                containingGroup = layout.projects.first(where: { group in
                    guard let folderPath = group.folder?.folderPath else { return false }
                    return normWorkspace == folderPath || normWorkspace.hasPrefix(folderPath + "/")
                })
            } else {
                containingGroup = nil
            }

        case let .container(containerID, _, _):
            containingGroup = allGroups.first { group in
                group.containers.contains(where: { $0.containerID == containerID })
                    || group.composeStacks.contains(where: { stack in
                        stack.services.contains(where: { $0.containerID == containerID })
                    })
            }
        }

        if let group = containingGroup, !isGroupExpanded(group.id, kind: group.kind) {
            setGroupExpanded(group.id, true)
        }
    }

    public func openConsole(for port: ListeningPort) {
        if port.source == .composeService {
            if let containerTarget = resolveContainerTarget(for: port) {
                openConsole(for: containerTarget)
                return
            }
        }
        if let supervised = supervisedLog(for: port), let pid = supervised.pid, pid > 0 {
            openConsole(for: .hostProcess(pid: pid))
        } else if port.pid > 0 {
            openConsole(for: .hostProcess(pid: port.pid))
        } else {
            openConsoleWindow()
        }
    }

    public func openConsole(for stack: ComposeStack, service: ComposeServiceInstance? = nil) {
        if let targetService = service ?? stack.services.first {
            openConsole(
                for: .container(
                    containerID: targetService.containerID,
                    projectName: stack.projectName,
                    serviceName: targetService.serviceName
                )
            )
        } else {
            openConsoleWindow()
        }
    }

    public func clearConsoleLogs() {
        logSession.entries.removeAll(keepingCapacity: false)
        Task { [processLogService] in
            await processLogService.clearLogs()
        }
    }

    private func scopedConsoleProcesses() -> [SystemProcess] {
        let currentUID = currentUIDProvider()
        switch consoleScope {
        case .all:
            return allProcesses
        case .user:
            return allProcesses.filter { $0.uid == currentUID }
        case .portsAndContainers:
            return allProcesses.filter { !$0.listeningPorts.isEmpty || $0.isSupervised }
        }
    }

    private func sortConsoleProcesses(_ processes: [SystemProcess]) -> [SystemProcess] {
        processes.sorted { lhs, rhs in
            switch consoleSortOrder {
            case .cpu:
                if lhs.cpuPercent != rhs.cpuPercent {
                    return lhs.cpuPercent > rhs.cpuPercent
                }
                return lhs.pid < rhs.pid
            case .memory:
                if lhs.memoryBytes != rhs.memoryBytes {
                    return lhs.memoryBytes > rhs.memoryBytes
                }
                return lhs.pid < rhs.pid
            case .name:
                let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if cmp != .orderedSame {
                    return cmp == .orderedAscending
                }
                return lhs.pid < rhs.pid
            case .pid:
                return lhs.pid < rhs.pid
            }
        }
    }

    private var allConsoleContainers: [ConsoleSidebarContainerItem] {
        var items: [ConsoleSidebarContainerItem] = []
        for stack in activeComposeStacks {
            for svc in stack.services {
                items.append(
                    ConsoleSidebarContainerItem(
                        containerID: svc.containerID,
                        projectName: stack.projectName,
                        serviceName: svc.serviceName,
                        state: svc.state,
                        publishedPorts: svc.publishedPorts,
                        workingDirectory: stack.workingDirectory
                    )
                )
            }
        }
        return items.sorted { lhs, rhs in
            let projCmp = lhs.projectName.localizedCaseInsensitiveCompare(rhs.projectName)
            if projCmp != .orderedSame {
                return projCmp == .orderedAscending
            }
            return lhs.serviceName.localizedCaseInsensitiveCompare(rhs.serviceName) == .orderedAscending
        }
    }

    private nonisolated static func process(_ proc: SystemProcess, matchesQuery trimmed: String) -> Bool {
        String(proc.pid).contains(trimmed)
            || proc.name.lowercased().contains(trimmed)
            || (proc.commandLine?.lowercased().contains(trimmed) ?? false)
            || (proc.executablePath?.lowercased().contains(trimmed) ?? false)
            || (proc.workingDirectory?.lowercased().contains(trimmed) ?? false)
            || proc.listeningPorts.contains { String($0).contains(trimmed) }
    }

    private nonisolated static func container(_ item: ConsoleSidebarContainerItem, matchesQuery trimmed: String) -> Bool {
        item.containerID.lowercased().contains(trimmed)
            || item.serviceName.lowercased().contains(trimmed)
            || item.projectName.lowercased().contains(trimmed)
            || item.workingDirectory.lowercased().contains(trimmed)
            || item.publishedPorts.contains { String($0).contains(trimmed) }
    }

    private nonisolated static func port(_ port: ListeningPort, matchesQuery trimmed: String) -> Bool {
        String(port.port).contains(trimmed)
            || port.displayPort.contains(trimmed)
            || port.processName.lowercased().contains(trimmed)
            || (port.rootCommand?.lowercased().contains(trimmed) ?? false)
            || (port.composeServiceName?.lowercased().contains(trimmed) ?? false)
    }

    public var filteredConsoleProcesses: [SystemProcess] {
        let scoped = scopedConsoleProcesses()
        let trimmed = consoleSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let queried = trimmed.isEmpty ? scoped : scoped.filter { Self.process($0, matchesQuery: trimmed) }
        return sortConsoleProcesses(queried)
    }

    public var filteredConsoleContainers: [ConsoleSidebarContainerItem] {
        let items = allConsoleContainers
        let trimmed = consoleSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return items }
        return items.filter { Self.container($0, matchesQuery: trimmed) }
    }

    public var filteredConsoleLogEntries: [LogEntry] {
        let trimmed = logSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return logSession.entries.filter { entry in
            guard entry.severity >= minimumLogSeverity else { return false }
            if case let .specific(expectedSource) = logSourceFilter, entry.source != expectedSource {
                return false
            }
            guard !trimmed.isEmpty else { return true }
            if entry.message.lowercased().contains(trimmed) { return true }
            if let sub = entry.subsystem, sub.lowercased().contains(trimmed) { return true }
            if let cat = entry.category, cat.lowercased().contains(trimmed) { return true }
            if entry.source.displayName.lowercased().contains(trimmed) { return true }
            return false
        }
    }

    public var selectedConsoleProcess: SystemProcess? {
        guard case let .hostProcess(pid) = selectedConsoleTarget else { return nil }
        if let found = allProcesses.first(where: { $0.pid == pid }) {
            return found
        }
        if let portMatch = hostPorts.first(where: { $0.pid == pid }) {
            return SystemProcess(
                pid: portMatch.pid,
                ppid: portMatch.ppid,
                pgid: portMatch.pgid,
                uid: portMatch.uid,
                name: portMatch.processName,
                executablePath: portMatch.executablePath,
                commandLine: portMatch.rootCommand,
                workingDirectory: portMatch.workingDirectory,
                cpuPercent: portMatch.cpuPercent,
                memoryBytes: portMatch.memoryBytes,
                listeningPorts: [portMatch.port],
                isSupervised: supervisedProcesses.contains { $0.pid == pid && ($0.state == .running || $0.state == .starting) }
            )
        }
        return nil
    }

    public var selectedConsoleContainer: ConsoleSidebarContainerItem? {
        guard case let .container(containerID, _, _) = selectedConsoleTarget else { return nil }
        return filteredConsoleContainers.first { $0.containerID == containerID }
            ?? activeComposeStacks.lazy.flatMap { stack in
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
    }

    public var relaunchCandidateForSelectedProcess: RelaunchCandidate? {
        guard let proc = selectedConsoleProcess, !proc.isSupervised else { return nil }
        let currentUID = currentUIDProvider()
        guard currentUID == 0 || proc.uid == currentUID else { return nil }

        if let matchingPort = hostPorts.first(where: { $0.pid == proc.pid || $0.rootPID == proc.pid }) {
            let overrideCmd = matchingPort.workspaceID.flatMap { preferences.restartCommand(forWorkspace: $0) }
            let command = (overrideCmd ?? matchingPort.rootCommand ?? proc.commandLine ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let cwd = matchingPort.rootWorkingDirectory ?? matchingPort.workingDirectory ?? proc.workingDirectory ?? ""
            if !command.isEmpty && !cwd.isEmpty {
                return RelaunchCandidate(
                    command: command,
                    workingDirectory: cwd,
                    port: matchingPort.port,
                    matchingPort: matchingPort
                )
            }
        }

        let command = (proc.commandLine ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cwd = (proc.workingDirectory ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty, !cwd.isEmpty else { return nil }
        return RelaunchCandidate(
            command: command,
            workingDirectory: cwd,
            port: proc.listeningPorts.first,
            matchingPort: nil
        )
    }

    public func relaunchSelectedProcessSupervised() async {
        guard let proc = selectedConsoleProcess,
              let candidate = relaunchCandidateForSelectedProcess else {
            return
        }
        await ensureLogServiceCallbackConfigured()
        await ensureSupervisorCallbackConfigured()
        do {
            let launched: SupervisedProcess
            if let port = candidate.matchingPort {
                launched = try await supervisor.restart(port: port, commandOverride: candidate.command)
            } else {
                _ = await supervisor.terminateTargets(
                    pid: proc.pid,
                    rootPID: proc.pid,
                    pgid: proc.pgid,
                    port: candidate.port
                )
                launched = try await supervisor.launchSupervised(
                    command: candidate.command,
                    workingDirectory: candidate.workingDirectory,
                    port: candidate.port
                )
            }
            self.supervisedProcesses = await supervisor.allSupervisedProcesses()
            if let newPID = launched.pid, newPID > 0 {
                selectConsoleTarget(.hostProcess(pid: newPID))
            }
            await refreshNow()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func terminateSelectedProcess() async {
        guard let proc = selectedConsoleProcess else { return }
        _ = await supervisor.terminateTargets(
            pid: proc.pid,
            rootPID: proc.pid,
            pgid: proc.pgid,
            port: proc.listeningPorts.first
        )
        await refreshNow()
    }

    public func formattedVisibleLogsForClipboard() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return filteredConsoleLogEntries.map { entry in
            let ts = formatter.string(from: entry.timestamp)
            return "[\(ts)] [\(entry.source.shortBadgeLabel)] [\(entry.severity.displayName)] \(entry.message)"
        }.joined(separator: "\n")
    }

    private func resolveContainerTarget(for port: ListeningPort) -> ConsoleTarget? {
        // Compose port IDs follow `compose:<port>:<containerID>:<serviceName>`
        let parts = port.id.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        if parts.count == 4, parts[0] == "compose", !parts[2].isEmpty {
            let containerID = String(parts[2])
            let projectName = port.composeProjectName ?? "compose"
            let serviceName = port.composeServiceName ?? String(parts[3])
            return .container(
                containerID: containerID,
                projectName: projectName,
                serviceName: serviceName
            )
        }
        for stack in activeComposeStacks {
            if let project = port.composeProjectName, stack.projectName != project {
                continue
            }
            if let svc = stack.services.first(where: {
                $0.serviceName == port.composeServiceName || $0.publishedPorts.contains(port.port)
            }) {
                return .container(
                    containerID: svc.containerID,
                    projectName: stack.projectName,
                    serviceName: svc.serviceName
                )
            }
        }
        return nil
    }

    private func handleConsoleTargetChanged(_ target: ConsoleTarget?) {
        logSourceFilter = .all
        isLogTailPaused = false
        logTargetTask?.cancel()
        let procsSnapshot = self.supervisedProcesses
        logTargetTask = Task { [weak self] in
            guard let self else { return }
            await self.ensureLogServiceCallbackConfigured()
            guard !Task.isCancelled else { return }
            await self.processLogService.selectTarget(target, supervisedProcesses: procsSnapshot)
        }
    }

    private func ensureLogServiceCallbackConfigured() async {
        guard !logServiceCallbackConfigured else { return }
        logServiceCallbackConfigured = true
        await processLogService.setOnUpdate { [weak self] snapshot in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.selectedConsoleTarget == snapshot.target || snapshot.target == nil {
                    self.logSession = snapshot
                }
            }
        }
    }

    private func ensureSupervisorCallbackConfigured() async {
        guard !supervisorCallbackConfigured else { return }
        supervisorCallbackConfigured = true
        await supervisor.setOnChange { [weak self] updatedProcs in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.supervisedProcesses = updatedProcs
                await self.processLogService.notifySupervisedProcesses(updatedProcs)
            }
        }
    }

    // MARK: - Private Polling Loop

    private func reschedulePollLoop() {
        pollLoopTask?.cancel()
        let interval = currentPollInterval
        pollLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                let ns = UInt64(interval * 1_000_000_000)
                do {
                    try await Task.sleep(nanoseconds: ns)
                } catch {
                    break
                }
                guard !Task.isCancelled, let self, self.isRunning else { break }
                await self.refreshNow()
            }
        }
    }
}
