import Foundation
import Observation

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
    public private(set) var currentPollInterval: TimeInterval
    public private(set) var refreshCount: Int = 0

    public private(set) var repositories: [WorkspaceRepo] = []
    public private(set) var hostPorts: [ListeningPort] = []
    public private(set) var composePorts: [ListeningPort] = []
    public private(set) var activeComposeStacks: [ComposeStack] = []
    public private(set) var supervisedProcesses: [SupervisedProcess] = []
    public private(set) var isDockerDaemonOnline: Bool = true
    public private(set) var busyStackIDs: Set<String> = []
    public private(set) var busyPortIDs: Set<String> = []
    public var lastErrorMessage: String?
    public var searchQuery: String = ""
    public var activeLogProcessID: String?
    public var popoverContentHeight: Double = 0

    public private(set) var preferences: AppPreferences
    public private(set) var installedTools: [ExternalToolApp] = []

    public let preferencesStore: any PreferencesPersisting
    public let repoIndex: WorkspaceRepoIndex
    public let portProbe: any PortProbing
    public let supervisor: ProcessSupervisor
    public let composeService: DockerComposeService
    public let toolLauncher: any ExternalToolLaunching
    public let loginItemManager: any LoginItemManaging

    private var pollLoopTask: Task<Void, Never>?

    public init(
        preferencesStore: any PreferencesPersisting = PreferencesStore(),
        repoIndex: WorkspaceRepoIndex = WorkspaceRepoIndex(),
        portProbe: any PortProbing = PortProbe(),
        supervisor: ProcessSupervisor? = nil,
        composeService: DockerComposeService? = nil,
        toolLauncher: any ExternalToolLaunching = ExternalToolService(),
        loginItemManager: any LoginItemManaging = SystemLoginItemManager(),
        openPollInterval: TimeInterval = RuntimeStore.defaultOpenPollInterval,
        closedPollInterval: TimeInterval = RuntimeStore.defaultClosedPollInterval
    ) {
        self.preferencesStore = preferencesStore
        self.repoIndex = repoIndex
        self.portProbe = portProbe
        self.supervisor = supervisor ?? ProcessSupervisor(portProbe: portProbe)
        self.composeService = composeService ?? DockerComposeService(
            repositoriesProvider: { [repoIndex] in
                await repoIndex.allRepositories()
            }
        )
        self.toolLauncher = toolLauncher
        self.loginItemManager = loginItemManager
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
        currentPollInterval = isPopoverOpen ? openPollInterval : closedPollInterval

        let roots = preferences.watchedWorkspaceRoots
        let indexRef = self.repoIndex
        Task { [weak self] in
            guard let self else { return }
            await self.repoIndex.setOnChange { [weak self] updatedRepos in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.repositories = updatedRepos
                    _ = await self.composeService.refreshSnapshot()
                }
            }
            await self.supervisor.setOnChange { [weak self] updatedProcs in
                Task { @MainActor [weak self] in
                    self?.supervisedProcesses = updatedProcs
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
        Task { [repoIndex, composeService] in
            await repoIndex.stopWatching()
            await composeService.stopMonitoring()
        }
    }

    public func setPopoverOpen(_ isOpen: Bool) {
        let wasOpen = isPopoverOpen
        isPopoverOpen = isOpen
        let nextInterval = isOpen ? openPollInterval : closedPollInterval
        let intervalChanged = (currentPollInterval != nextInterval)
        currentPollInterval = nextInterval

        if isRunning && intervalChanged {
            reschedulePollLoop()
        }
        if isRunning && isOpen && !wasOpen {
            Task { [weak self] in
                await self?.refreshNow()
            }
        }
    }

    public func refreshNow() async {
        let probe = self.portProbe
        let prefsSnapshot = self.preferences
        let composeAttributedPorts = Set(composePorts.map(\.port))

        let rawSamples = await Task.detached(priority: .utility) {
            probe.scanListeners()
        }.value

        var resolvedPorts: [ListeningPort] = []
        var activeWorktreeCandidatePaths = Set<String>()

        for sample in rawSamples {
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
