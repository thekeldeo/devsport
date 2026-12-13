import AppKit
import Darwin
import Foundation
import Observation
import SwiftUI

public enum StructuredLogExpandedMode: Equatable, Hashable, Sendable {
    case primary
    case embeddedSQL
    case expandedNestedJSON
}

public enum ConsoleSortOrder: String, CaseIterable, Equatable, Hashable, Sendable {
    case firstSeen
    case cpu
    case memory
    case name
    case pid

    public var displayName: String {
        switch self {
        case .firstSeen: return "Order Appeared"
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
    public var imageName: String?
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
        imageName: String? = nil,
        state: String,
        publishedPorts: [UInt16] = [],
        workingDirectory: String
    ) {
        self.containerID = containerID
        self.projectName = projectName
        self.serviceName = serviceName
        self.imageName = imageName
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
    public private(set) var isRefreshing: Bool = false
    public private(set) var isAttachingLogStream: Bool = false
    public private(set) var currentPollInterval: TimeInterval
    public private(set) var refreshCount: Int = 0

    public private(set) var repositories: [WorkspaceRepo] = [] { didSet { consoleSidebarVersion &+= 1 } }
    public private(set) var hostPorts: [ListeningPort] = [] {
        didSet {
            consoleSidebarVersion &+= 1
            processGraphVersion &+= 1
        }
    }
    public private(set) var composePorts: [ListeningPort] = [] { didSet { consoleSidebarVersion &+= 1 } }
    public private(set) var activeComposeStacks: [ComposeStack] = [] { didSet { consoleSidebarVersion &+= 1 } }
    private var standaloneContainers: [ConsoleSidebarContainerItem] = [] { didSet { consoleSidebarVersion &+= 1 } }
    public private(set) var supervisedProcesses: [SupervisedProcess] = [] {
        didSet {
            // The console sidebar and detail headers only need process identity and lifecycle.
            // Avoid invalidating projections or SwiftUI views each time a log buffer changes.
            let summaries = supervisedProcesses.map { process -> SupervisedProcess in
                var summary = process
                summary.logBuffer = LogRingBuffer()
                return summary
            }
            if supervisedLifecycleSummaries != summaries {
                supervisedLifecycleSummaries = summaries
            }
        }
    }
    private var supervisedLifecycleSummaries = [SupervisedProcess]() { didSet { consoleSidebarVersion &+= 1 } }
    private var sidebarSupervisors: [SupervisedProcess] {
        supervisedLifecycleSummaries.filter { $0.state == .running || $0.state == .starting }
    }
    public private(set) var allProcesses: [SystemProcess] = [] {
        didSet {
            consoleSidebarVersion &+= 1
            processGraphVersion &+= 1
        }
    }
    private var rawProcessSnapshotByPID: [Int32: RawProcessInfo] = [:] {
        didSet { processGraphVersion &+= 1 }
    }
    public private(set) var isDockerDaemonOnline: Bool = true { didSet { consoleSidebarVersion &+= 1 } }
    public private(set) var busyStackIDs: Set<String> = []
    public private(set) var busyPortIDs: Set<String> = []
    public private(set) var busySavedProjectIDs: Set<UUID> = []
    public private(set) var busySavedProcessIDs: Set<UUID> = []
    public private(set) var busyHistoryIDs: Set<String> = []
    public private(set) var savedProcessTransitions: [UUID: RuntimeTransitionPhase] = [:]
    public private(set) var savedProjectTransitions: [UUID: RuntimeTransitionPhase] = [:]
    public private(set) var historyTransitions: [String: RuntimeTransitionPhase] = [:]
    public private(set) var hostPIDTransitions: [Int32: RuntimeTransitionPhase] = [:]
    public var lastErrorMessage: String?
    public var searchQuery: String = ""
    public var selectedPopoverTab: RuntimeTab = .dev
    public var activeLogProcessID: String?
    public var activeSavedProjectDraft: SavedProjectEditorDraft?
    public var popoverContentHeight: Double = 0

    public var showDockerItems: Bool {
        get { preferences.showDockerItems }
        set { setShowDockerItems(newValue) }
    }

    public var showRunningOnly: Bool {
        get { preferences.showRunningOnly }
        set { setShowRunningOnly(newValue) }
    }

    public var filterState: RuntimeFilterState {
        RuntimeFilterState(
            showDockerItems: preferences.showDockerItems,
            showRunningOnly: preferences.showRunningOnly,
            searchQuery: searchQuery
        )
    }

    // MARK: - Console State

    private var isSyncingConsoleSelection: Bool = false

    public var selectedConsoleItems: Set<ConsoleSidebarItem> = [] {
        didSet {
            guard !isSyncingConsoleSelection, selectedConsoleItems != oldValue else { return }
            syncSelectedConsoleTargetFromItems()
        }
    }

    public var selectedConsoleTarget: ConsoleTarget? {
        didSet {
            guard !isSyncingConsoleSelection else { return }
            isSyncingConsoleSelection = true
            if let target = selectedConsoleTarget {
                selectedConsoleItems = [target.sidebarItem]
            } else {
                selectedConsoleItems = []
            }
            isSyncingConsoleSelection = false
            syncLogTargetsIfNeeded(resetUIState: selectedConsoleTarget != oldValue)
        }
    }
    private struct ProcessTopologyIndex {
        let version: UInt64
        let childrenByPPID: [Int32: [Int32]]
        let pidsByPGID: [Int32: [Int32]]
        let processByPID: [Int32: SystemProcess]
    }

    private(set) var consoleSidebarVersion: UInt64 = 0
    @ObservationIgnored private var processGraphVersion: UInt64 = 0
    @ObservationIgnored private var cachedProcessTopologyIndex: ProcessTopologyIndex?
    @ObservationIgnored private var cachedConsoleSavedProjects: (version: UInt64, value: [SavedProjectProjection])?
    @ObservationIgnored internal var consoleSavedProjectsComputeCount = 0
    @ObservationIgnored private var cachedConsoleLayout: (version: UInt64, value: (projects: [RuntimeGroup], other: [RuntimeGroup]))?
    public var consoleTab: RuntimeTab = .dev { didSet { consoleSidebarVersion &+= 1 } }
    public var consoleSearchQuery: String = "" { didSet { consoleSidebarVersion &+= 1 } }
    public var consoleSortOrder: ConsoleSortOrder = .firstSeen { didSet { consoleSidebarVersion &+= 1 } }
    public var showIgnoredConsoleItems: Bool = false { didSet { consoleSidebarVersion &+= 1 } }
    public var consoleDropTargetedProjectID: UUID? = nil
    public var consoleDropTargetedProcessID: UUID? = nil

    public private(set) var logSession = ProcessLogSessionSnapshot() {
        didSet {
            if let previous = oldValue.pages.first?.sequence {
                let first = logSession.pages.first?.sequence ?? ((oldValue.lastSequence ?? previous) &+ 1)
                if logSession.entryCount == 0 || first / 128 != previous / 128 {
                    Task { [logDecorations] in await logDecorations.expire(before: first) }
                }
            }
            var metadata = logSession
            metadata.pages = LogPages()
            metadata.revision = 0
            if metadata != logMetadata { logMetadata = metadata }
            if hasLogEntries != (logSession.entryCount > 0) { hasLogEntries = logSession.entryCount > 0 }
            if isAttachingLogStream != logSession.isAttaching { isAttachingLogStream = logSession.isAttaching }
            scheduleProjection()
        }
    }
    public private(set) var logMetadata = ProcessLogSessionSnapshot()
    public private(set) var hasLogEntries = false
    public private(set) var hasDisplayedErrors = false
    public private(set) var hasDisplayedRows = false
    @ObservationIgnored private var lastErrorSequence: UInt64?
    @ObservationIgnored private var lastCheckedSequence: UInt64?
    private func updateLogActions() {
        let rows = displayedLogRows
        if hasDisplayedRows != !rows.isEmpty { hasDisplayedRows = !rows.isEmpty }
        if let projected {
            if hasDisplayedErrors != projected.hasErrors { hasDisplayedErrors = projected.hasErrors }
            lastCheckedSequence = nil
            lastErrorSequence = nil
            return
        }
        if let first = rows.first, let last = rows.last {
            if let seq = lastErrorSequence, seq < first.sequence { lastErrorSequence = nil }
            let start = lastCheckedSequence.map { rows.lowerBound($0 &+ 1) } ?? 0
            if let newError = rows[start...].last(where: { $0.severity >= .error }) {
                lastErrorSequence = newError.sequence
            }
            lastCheckedSequence = last.sequence
        } else {
            lastCheckedSequence = nil
            lastErrorSequence = nil
        }
        if hasDisplayedErrors != (lastErrorSequence != nil) { hasDisplayedErrors = lastErrorSequence != nil }
    }
    public var displayedLogRows: LogRows {
        if projected != nil || isLogSearchPending { return LogRows(pages: LogPages(), filtered: displayedLogEntries) }
        return LogRows(pages: logSession.pages, filtered: nil)
    }
    @ObservationIgnored private var projectionWorker = LogProjectionWorker()
    @ObservationIgnored private var projectionTask: Task<Void, Never>?
    @ObservationIgnored private var projectionRequest: LogProjectionRequest?
    private var projected: LogProjectionResult?
    public private(set) var isLogSearchPending = false
    public var displayedLogQuery: String { projected?.request.query ?? "" }
    public var displayedLogEntries: [LogEntry] {
        if let projected { return projected.entries }
        if isLogSearchPending && (logSearchMode == .filter || !mutedLogTargetIDs.isEmpty ||
            logSourceFilter != .all || minimumLogSeverity != .debug ||
            (processLogsOnly && logSession.activeSources.contains(.unifiedLog))) { return [] }
        return logSession.entries
    }
    public var displayedLogIndex: LogSearchIndex { projected?.index ?? LogSearchIndex() }
    public var logSearchQuery: String = "" {
        didSet {
            if logSearchQuery != oldValue {
                scheduleProjection()
                activeSearchMatchIndex = 0
            }
        }
    }
    public var logSearchMode: LogSearchMode = .filter {
        didSet {
            if logSearchMode != oldValue {
                scheduleProjection()
                activeSearchMatchIndex = 0
            }
        }
    }
    public var logSourceFilter: LogSourceFilter = .all {
        didSet {
            guard logSourceFilter != oldValue else { return }
            scheduleProjection()
        }
    }
    public var minimumLogSeverity: LogSeverity = .debug {
        didSet {
            guard minimumLogSeverity != oldValue else { return }
            scheduleProjection()
        }
    }
    public var isLogTailPaused: Bool = false
    /// When true (default), only process output (stdout, log files, docker) is shown; os_log noise is hidden and not streamed.
    public var processLogsOnly: Bool = true {
        didSet {
            guard processLogsOnly != oldValue else { return }
            scheduleProjection()
            activeSearchMatchIndex = 0
            syncLogTargetsIfNeeded(force: true, resetUIState: false)
        }
    }
    public var mutedLogTargetIDs: Set<String> = [] {
        didSet {
            guard mutedLogTargetIDs != oldValue else { return }
            scheduleProjection()
        }
    }
    public var selectedLogEntryIDs: Set<UInt64> = []
    public var lastSelectedLogEntryID: UInt64? = nil
    public var expandedStructuredLogEntryIDs: Set<UInt64> = [] {
        didSet {
            guard expandedStructuredLogEntryIDs != oldValue else { return }
            scheduleProjection()
        }
    }
    public var expandedStructuredViewModes: [UInt64: StructuredLogExpandedMode] = [:] {
        didSet {
            guard expandedStructuredViewModes != oldValue else { return }
            scheduleProjection()
        }
    }
    public let logDecorations = LogDecorations()
    public var activeSearchMatchIndex: Int = 0
    public var searchScrollTargetSequence: UInt64? = nil
    public var searchScrollRequestToken: Int = 0
    public var aiExportStatusMessage: String? = nil

    public var consoleDetailTab: ConsoleDetailTab = .logs
    public private(set) var logNotes: [LogNoteEntry] = []
    public var notesSearchQuery = ""
    public var notesServiceFilter: String? = nil
    public var notesPayloadFilter: LogNotePayloadFilter = .all
    public var notesSeverityFilter: LogSeverity? = nil
    public var notesTagFilter: String? = nil
    public var compareNoteIDs: [UUID] = []
    public private(set) var activeNoteDiff: LogNoteDiffResult? = nil
    public private(set) var isComputingNoteDiff = false
    public var noteDiffChangesOnly = true
    public var timingBaselineNoteID: UUID? = nil
    private var logNoteAnalysisCache = LogNoteAnalysisCache()

    public var onOpenConsoleWindow: (@MainActor () -> Void)?

    public private(set) var preferences: AppPreferences { didSet { consoleSidebarVersion &+= 1 } }
    public private(set) var installedTools: [ExternalToolApp] = []
    public private(set) var installedAICLIs: [InstalledAIAgentCLI] = []

    public let featureFlags: DevBarFeatureFlags
    public let preferencesStore: any PreferencesPersisting
    public let notesStore: any LogNotesPersisting
    public let repoIndex: WorkspaceRepoIndex
    public let portProbe: any PortProbing
    public let supervisor: ProcessSupervisor
    public let composeService: DockerComposeService
    public let processLogService: ProcessLogService
    public let toolLauncher: any ExternalToolLaunching
    public let loginItemManager: any LoginItemManaging
    private let currentUIDProvider: @Sendable () -> UInt32
    private let dateProvider: @Sendable () -> Date
    private let aiCLIDiscoverer: @Sendable () -> [InstalledAIAgentCLI]

    private var pollLoopTask: Task<Void, Never>?
    @ObservationIgnored private var windowGeneration = 0
    @ObservationIgnored private var clearEpoch: UInt64 = 0
    @ObservationIgnored private var logRequestID: UUID?
    private var logTargetTask: Task<Void, Never>?
    @ObservationIgnored private var logNotesDebounceTask: Task<Void, Never>?
    @ObservationIgnored private var logNotesWriteTask: Task<Void, Never>?
    @ObservationIgnored private var noteDiffTask: Task<Void, Never>?
    @ObservationIgnored private var hasPendingLogNotesPersistence = false
    private var logServiceCallbackConfigured = false
    private var supervisorCallbackConfigured = false
    private var lastPersistedHistoryDates: [String: Date] = [:]
    private var hasPendingHistoryPersistence = false
    @ObservationIgnored private var lastDispatchedLogTargets: [ProcessLogTargetDescriptor] = []
    @ObservationIgnored private var lastDispatchedReplay: [ReplayStamp] = []
    @ObservationIgnored private(set) var replayConstructionCount = 0
    @ObservationIgnored private let structuredLogCache = RuntimeStoreStructuredLogCache()
    @ObservationIgnored private let filteredLogCache = RuntimeStoreFilteredLogCache()
    @ObservationIgnored private let searchIndexCache = RuntimeStoreSearchIndexCache()
    @ObservationIgnored private var nextProcessFirstSeenSeq: UInt64 = 1
    @ObservationIgnored private var processFirstSeenOrder: [Int32: UInt64] = [:]

    public init(
        featureFlags: DevBarFeatureFlags = .default,
        preferencesStore: any PreferencesPersisting = PreferencesStore(),
        notesStore: (any LogNotesPersisting)? = nil,
        repoIndex: WorkspaceRepoIndex = WorkspaceRepoIndex(),
        portProbe: any PortProbing = PortProbe(),
        supervisor: ProcessSupervisor? = nil,
        composeService: DockerComposeService? = nil,
        processLogService: ProcessLogService? = nil,
        toolLauncher: any ExternalToolLaunching = ExternalToolService(),
        loginItemManager: any LoginItemManaging = SystemLoginItemManager(),
        currentUIDProvider: @escaping @Sendable () -> UInt32 = { getuid() },
        openPollInterval: TimeInterval = RuntimeStore.defaultOpenPollInterval,
        closedPollInterval: TimeInterval = RuntimeStore.defaultClosedPollInterval,
        dateProvider: @escaping @Sendable () -> Date = { Date() },
        aiCLIDiscoverer: @escaping @Sendable () -> [InstalledAIAgentCLI] = { AILogExportService.discoverInstalledCLIs() }
    ) {
        self.featureFlags = featureFlags
        self.preferencesStore = preferencesStore
        let isTestHost = Bundle.allBundles.contains { $0.bundleURL.pathExtension == "xctest" }
            || CommandLine.arguments.contains("--testing-library")
        let resolvedNotesStore = notesStore ?? (isTestHost ? LogNotesStore.inMemoryStore() : LogNotesStore.defaultFileStore())
        self.notesStore = resolvedNotesStore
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
            supervisor: resolvedSupervisor,
            // The legacy list still diffs retained history on every update.
            flushInterval: ProcessInfo.processInfo.environment["DEVBAR_LOG_VIEW"] == "swift" ? 0.1 : 0.033
        )
        self.toolLauncher = toolLauncher
        self.loginItemManager = loginItemManager
        self.currentUIDProvider = currentUIDProvider
        self.dateProvider = dateProvider
        self.aiCLIDiscoverer = aiCLIDiscoverer
        self.openPollInterval = max(0.05, openPollInterval)
        self.closedPollInterval = max(0.10, closedPollInterval)
        self.currentPollInterval = max(0.10, closedPollInterval)
        let loadedPreferences = preferencesStore.load()
        self.preferences = loadedPreferences
        self.lastPersistedHistoryDates = Dictionary(
            uniqueKeysWithValues: loadedPreferences.portHistory.map { ($0.id, $0.lastSeenAt) }
        )
        let loadedNotes = resolvedNotesStore.load()
        self.logNotes = loadedNotes
        self.installedTools = toolLauncher.discoverInstalledTools()
        self.installedAICLIs = aiCLIDiscoverer()
        if !loadedNotes.isEmpty {
            prepareStructuredLogNotes(loadedNotes)
        }
    }

    // MARK: - Lifecycle & Adaptive Polling

    #if CONSOLE_BENCHMARK
    public func prepareConsoleBenchmark() async {
        await ensureSupervisorCallbackConfigured()
        await ensureLogServiceCallbackConfigured()
        isRunning = true
    }
    #endif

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
                        standaloneContainers: update.standaloneContainers,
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
        isAttachingLogStream = false
        pollLoopTask?.cancel()
        pollLoopTask = nil
        logTargetTask?.cancel()
        logTargetTask = nil
        if hasPendingHistoryPersistence {
            persistPreferencesSilently()
        }
        if hasPendingLogNotesPersistence {
            logNotesDebounceTask?.cancel()
            logNotesDebounceTask = nil
            hasPendingLogNotesPersistence = false
            try? notesStore.save(logNotes)
        }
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
        if wasConsoleOpen != isOpen { windowGeneration &+= 1 }
        isConsoleWindowOpen = isOpen
        updatePollingAfterUIVisibilityChange(wasActive: wasActive, becameOpenNow: isOpen && !wasConsoleOpen)

        if isOpen && !wasConsoleOpen {
            let currentTargets = selectedLogTargets
            if !currentTargets.isEmpty && (logSession.targets != currentTargets || !logSession.isStreaming) {
                syncLogTargetsIfNeeded(force: true, resetUIState: false)
            }
        } else if !isOpen && wasConsoleOpen {
            logTargetTask?.cancel()
            logRequestID = nil
            logSession = ProcessLogSessionSnapshot()
            lastDispatchedLogTargets = []
            lastDispatchedReplay = []
            logTargetTask = Task { [processLogService] in
                guard !Task.isCancelled else { return }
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

    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var pendingRefresh: [CheckedContinuation<Void, Never>] = []

    /// Keep a single trailing refresh. Requests that arrive during a probe
    /// need a snapshot taken after their changes (e.g. a new Compose stack).
    public func refreshNow() async {
        await withCheckedContinuation { continuation in
            pendingRefresh.append(continuation)
            guard !refreshing else { return }
            refreshing = true
            isRefreshing = true
            Task {
                while !pendingRefresh.isEmpty {
                    let waiters = pendingRefresh
                    pendingRefresh = []
                    await performRefresh()
                    for waiter in waiters { waiter.resume() }
                }
                refreshing = false
                isRefreshing = false
            }
        }
    }

    private func performRefresh() async {
        let probe = self.portProbe
        let prefsSnapshot = self.preferences
        let composeAttributedPorts = Set(composePorts.map(\.port))
        let generation = windowGeneration
        let includeAllProcesses = self.isConsoleWindowOpen
        let activeHints = Array(prefsSnapshot.savedProcessAttachmentHints.values)

        let (rawSamples, rawAllProcesses, hintRawMap) = await Task.detached(priority: .utility) {
            ConsoleTrace.event("ScanBegin")
            let listeners = probe.scanListeners()
            let allProcs = includeAllProcesses ? probe.scanAllProcesses() : []
            var inspectedHints: [Int32: RawProcessInfo] = [:]
            if !includeAllProcesses, !activeHints.isEmpty {
                var seeds = Set<Int32>()
                for hint in activeHints {
                    if hint.pid > 1 { seeds.insert(hint.pid) }
                    if let rootPID = hint.rootPID, rootPID > 1 { seeds.insert(rootPID) }
                }
                for seed in seeds {
                    var cursor = seed
                    var hops = 0
                    while cursor > 1 && hops < 16 && inspectedHints[cursor] == nil {
                        guard let info = probe.inspectProcess(pid: cursor) else { break }
                        inspectedHints[cursor] = info
                        if info.ppid == cursor { break }
                        cursor = info.ppid
                        hops += 1
                    }
                }
            }
            ConsoleTrace.event("ScanEnd")
            return (listeners, allProcs, inspectedHints)
        }.value

        self.supervisedProcesses = await supervisor.allSupervisedProcesses()

        ConsoleTrace.event("MapBegin")
        var rawProcessMap: [Int32: RawProcessInfo] = [:]
        var rawProcessSampleMap: [Int32: RawProcessSample] = [:]
        if includeAllProcesses {
            rawProcessMap.reserveCapacity(rawAllProcesses.count)
            rawProcessSampleMap.reserveCapacity(rawAllProcesses.count)
            for sample in rawAllProcesses {
                rawProcessMap[sample.process.pid] = sample.process
                rawProcessSampleMap[sample.process.pid] = sample
            }
        }
        var snapshotMap = rawProcessMap
        for (pid, info) in hintRawMap where snapshotMap[pid] == nil {
            snapshotMap[pid] = info
        }
        for sample in rawSamples {
            snapshotMap[sample.process.pid] = sample.process
        }

        var resolvedPorts: [ListeningPort] = []
        var activeWorktreeCandidatePaths = Set<String>()

        for sample in rawSamples {
            // Suppress duplicate VM proxy host socket when Compose already attributes this published port
            if composeAttributedPorts.contains(sample.port),
               PortClassifier.isContainerRuntimeProxy(sample.process) {
                continue
            }

            let root = ProcessTreeResolver.resolveRoot(for: sample.process) { pid in
                if let cached = snapshotMap[pid] {
                    return cached
                }
                if let inspected = probe.inspectProcess(pid: pid) {
                    snapshotMap[pid] = inspected
                    return inspected
                }
                return nil
            }
            let candidatePath = root.workingDirectory ?? sample.process.workingDirectory
            if let candidatePath {
                activeWorktreeCandidatePaths.insert(candidatePath)
            }
            let match = candidatePath == nil ? nil : await repoIndex.resolveWorkspace(forWorkingDirectory: candidatePath)
            let portModel = PortClassifier.buildListeningPort(
                from: sample,
                root: root,
                workspaceMatch: match,
                preferences: prefsSnapshot
            )
            resolvedPorts.append(portModel)
        }

        if includeAllProcesses && generation == windowGeneration {
            let activeSupervised = supervisedProcesses.filter {
                $0.state == .running || $0.state == .starting
            }
            let activeSupervisedPIDs = Set(activeSupervised.compactMap(\.pid))
            var activeSupervisedByPID: [Int32: SupervisedProcess] = [:]
            for sup in activeSupervised {
                if let pid = sup.pid, pid > 0 {
                    activeSupervisedByPID[pid] = sup
                }
            }

            func owningActiveSupervised(for port: ListeningPort) -> SupervisedProcess? {
                for sup in activeSupervised {
                    guard let supPID = sup.pid, supPID > 0, rawProcessMap[supPID] != nil else {
                        continue
                    }
                    if supPID == port.pid || supPID == port.rootPID {
                        return sup
                    }
                    if let supPGID = sup.pgid, supPGID > 1, supPGID == port.pgid {
                        return sup
                    }
                    var cursor = port.pid
                    var hops = 0
                    while cursor > 1 && hops < 16 {
                        if cursor == supPID {
                            return sup
                        }
                        guard let info = rawProcessMap[cursor], info.ppid != cursor else { break }
                        cursor = info.ppid
                        hops += 1
                    }
                }
                return nil
            }

            struct ProcessDisplayOverride {
                var name: String
                var command: String?
                var workingDirectory: String?
            }

            var portsByRepresentativePID: [Int32: [UInt16]] = [:]
            var delegatedChildListenerPIDs = Set<Int32>()
            var displayOverrideByPID: [Int32: ProcessDisplayOverride] = [:]
            var rolledUpCPUByPID: [Int32: Double] = [:]
            var rolledUpMemoryByPID: [Int32: UInt64] = [:]
            var rolledUpChildPIDs = Set<Int32>()

            for port in resolvedPorts where port.source == .hostProcess && port.pid > 0 {
                let representativePID: Int32
                if let sup = owningActiveSupervised(for: port), let supPID = sup.pid {
                    representativePID = supPID
                    if port.pid != supPID {
                        delegatedChildListenerPIDs.insert(port.pid)
                    }
                    if let rootPID = port.rootPID, rootPID > 0, rootPID != supPID {
                        delegatedChildListenerPIDs.insert(rootPID)
                    }
                    if displayOverrideByPID[supPID] == nil {
                        let preferredName = ProcessTreeResolver.displayName(forCommand: sup.command)
                            ?? port.processName
                        displayOverrideByPID[supPID] = ProcessDisplayOverride(
                            name: preferredName,
                            command: sup.command,
                            workingDirectory: sup.workspacePath
                        )
                    }
                } else if let rootPID = port.rootPID, rootPID > 0, rootPID != port.pid, rawProcessMap[rootPID] != nil {
                    representativePID = rootPID
                    delegatedChildListenerPIDs.insert(port.pid)
                    if displayOverrideByPID[rootPID] == nil {
                        displayOverrideByPID[rootPID] = ProcessDisplayOverride(
                            name: port.processName,
                            command: port.rootCommand,
                            workingDirectory: port.rootWorkingDirectory ?? port.workingDirectory
                        )
                    }
                } else {
                    representativePID = port.pid
                    if let raw = rawProcessMap[port.pid],
                       port.processName != raw.name,
                       displayOverrideByPID[port.pid] == nil {
                        displayOverrideByPID[port.pid] = ProcessDisplayOverride(
                            name: port.processName,
                            command: port.rootCommand,
                            workingDirectory: port.rootWorkingDirectory ?? port.workingDirectory
                        )
                    }
                }

                portsByRepresentativePID[representativePID, default: []].append(port.port)
                if representativePID != port.pid, rolledUpChildPIDs.insert(port.pid).inserted {
                    let childSample = rawProcessSampleMap[port.pid]
                    rolledUpCPUByPID[representativePID, default: 0] += childSample?.cpuPercent ?? port.cpuPercent
                    rolledUpMemoryByPID[representativePID, default: 0] += childSample?.process.memoryBytes ?? port.memoryBytes
                }
            }

            // Ensure active supervised processes display their parent script/command name even before a port binds.
            for (supPID, sup) in activeSupervisedByPID where displayOverrideByPID[supPID] == nil {
                guard let raw = rawProcessMap[supPID] else { continue }
                let lowerName = raw.name.lowercased()
                let isWrapperOrNode = ProcessTreeResolver.isBoundaryProcess(raw)
                    || lowerName == "node"
                    || lowerName == "nodejs"
                if isWrapperOrNode,
                   let derivedName = ProcessTreeResolver.displayName(forCommand: sup.command),
                   !derivedName.isEmpty {
                    displayOverrideByPID[supPID] = ProcessDisplayOverride(
                        name: derivedName,
                        command: sup.command,
                        workingDirectory: sup.workspacePath
                    )
                }
            }

            self.allProcesses = rawAllProcesses.map { sample in
                let info = sample.process
                let pid = info.pid
                let override = displayOverrideByPID[pid]
                let effectivePorts = delegatedChildListenerPIDs.contains(pid)
                    ? []
                    : (portsByRepresentativePID[pid] ?? [])
                return SystemProcess(
                    pid: pid,
                    ppid: info.ppid,
                    pgid: info.pgid,
                    uid: info.uid,
                    name: override?.name ?? info.name,
                    executablePath: info.executablePath,
                    commandLine: override?.command ?? info.commandLine,
                    workingDirectory: override?.workingDirectory ?? info.workingDirectory,
                    cpuPercent: sample.cpuPercent + (rolledUpCPUByPID[pid] ?? 0),
                    memoryBytes: info.memoryBytes + (rolledUpMemoryByPID[pid] ?? 0),
                    listeningPorts: effectivePorts,
                    isSupervised: activeSupervisedPIDs.contains(pid)
                )
            }

            let activePIDs = Set(allProcesses.map(\.pid))
            processFirstSeenOrder = processFirstSeenOrder.filter { activePIDs.contains($0.key) }
            let newlyVisible = allProcesses
                .filter { (!$0.listeningPorts.isEmpty || $0.isSupervised) && processFirstSeenOrder[$0.pid] == nil }
                .sorted { $0.pid < $1.pid }
            for proc in newlyVisible {
                processFirstSeenOrder[proc.pid] = nextProcessFirstSeenSeq
                nextProcessFirstSeenSeq &+= 1
            }
        }

        ConsoleTrace.event("MapEnd")
        for stack in activeComposeStacks {
            activeWorktreeCandidatePaths.insert(stack.workingDirectory)
        }

        await repoIndex.pruneDynamicWorkspaces(activePaths: activeWorktreeCandidatePaths)
        self.repositories = await repoIndex.allRepositories()
        self.rawProcessSnapshotByPID = snapshotMap
        self.hostPorts = resolvedPorts
        reconcileSavedProcessAttachmentHints(using: snapshotMap)
        recordPortHistory(for: allCombinedPorts, at: dateProvider())
        if generation == windowGeneration {
            pruneStaleConsoleSelection(includeAllProcesses: includeAllProcesses)
            syncSavedProcessTargetsIfNeeded()
        }
        ConsoleTrace.event("Publish")
        self.refreshCount += 1
    }

    // MARK: - Compose Snapshot Integration Point

    public func applyComposeSnapshot(
        stacks: [ComposeStack],
        ports: [ListeningPort],
        standaloneContainers: [ConsoleSidebarContainerItem] = [],
        daemonOnline: Bool
    ) async {
        self.activeComposeStacks = stacks
        self.composePorts = ports
        self.standaloneContainers = standaloneContainers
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
        installedAICLIs = aiCLIDiscoverer()
    }

    public func refreshInstalledAICLIs() {
        installedAICLIs = aiCLIDiscoverer()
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

    // MARK: - Port History

    private func effectiveRestartCommandOverride(for port: ListeningPort) -> String? {
        let portDir = port.rootWorkingDirectory ?? port.workingDirectory
        if let portDir, let dirOverride = preferences.restartCommand(forWorkspace: portDir) {
            return dirOverride
        }
        return port.workspaceID.flatMap { preferences.restartCommand(forWorkspace: $0) }
    }

    public nonisolated static func historyKey(for port: ListeningPort) -> String {
        let workingDirectory = PortHistoryItem.normalizeWorkingDirectory(
            port.rootWorkingDirectory ?? port.workingDirectory ?? port.workspaceID
        )
        let command = PortHistoryItem.normalizeCommand(port.rootCommand)
        return PortHistoryItem.deduplicationKey(
            workingDirectory: workingDirectory,
            command: command,
            port: port.port
        )
    }

    public func recordPortHistory(for ports: [ListeningPort], at timestamp: Date = Date()) {
        guard featureFlags.isProcessHistoryEnabled else { return }
        var byID = Dictionary(uniqueKeysWithValues: preferences.portHistory.map { ($0.id, $0) })
        var didMutateInMemory = false
        var needsDiskPersist = false

        for port in ports where port.tier != .systemNoise && !PortClassifier.isEphemeralOrTestHelperPort(port) {
            if port.source == .hostProcess {
                let effectiveCmd = port.rootCommand ?? port.executablePath
                let effectiveDir = port.rootWorkingDirectory ?? port.workingDirectory
                let isIgnoredHost = preferences.ignoredProcessRules.contains { rule in
                    rule.matchesHostProcess(
                        name: port.processName,
                        commandLine: effectiveCmd,
                        workingDirectory: effectiveDir
                    )
                }
                if isIgnoredHost {
                    continue
                }
            }
            let workingDirectory = PortHistoryItem.normalizeWorkingDirectory(
                port.rootWorkingDirectory ?? port.workingDirectory ?? port.workspaceID
            )
            let command = PortHistoryItem.normalizeCommand(port.rootCommand)
            let isDocker = PortClassifier.isDockerPort(port)
            let key = PortHistoryItem.deduplicationKey(
                workingDirectory: workingDirectory,
                command: command,
                port: port.port
            )

            if var existing = byID[key] {
                if existing.processName != port.processName || existing.isDocker != isDocker {
                    existing.processName = port.processName
                    existing.isDocker = isDocker
                    needsDiskPersist = true
                }
                if existing.lastSeenAt != timestamp {
                    existing.lastSeenAt = timestamp
                    didMutateInMemory = true
                }
                byID[key] = existing

                let lastPersisted = lastPersistedHistoryDates[key] ?? existing.firstSeenAt
                if timestamp.timeIntervalSince(lastPersisted) >= 60 {
                    needsDiskPersist = true
                }
            } else {
                byID[key] = PortHistoryItem(
                    id: key,
                    port: port.port,
                    processName: port.processName,
                    command: command,
                    workingDirectory: workingDirectory,
                    isDocker: isDocker,
                    firstSeenAt: timestamp,
                    lastSeenAt: timestamp
                )
                didMutateInMemory = true
                needsDiskPersist = true
            }
        }

        guard didMutateInMemory || needsDiskPersist else { return }

        var sorted = byID.values.sorted { lhs, rhs in
            if lhs.lastSeenAt != rhs.lastSeenAt {
                return lhs.lastSeenAt > rhs.lastSeenAt
            }
            if lhs.port != rhs.port {
                return lhs.port < rhs.port
            }
            return lhs.id < rhs.id
        }
        if sorted.count > PortHistoryItem.maxEntries {
            sorted = Array(sorted.prefix(PortHistoryItem.maxEntries))
            needsDiskPersist = true
        }

        preferences.portHistory = sorted
        if needsDiskPersist {
            persistPreferencesSilently()
        } else {
            hasPendingHistoryPersistence = true
        }
    }

    public func removeHistoryItem(id: String) {
        var next = preferences
        let before = next.portHistory.count
        next.portHistory.removeAll { $0.id == id }
        guard next.portHistory.count != before else { return }
        lastPersistedHistoryDates.removeValue(forKey: id)
        preferences = next
        persistPreferencesSilently()
    }

    public func clearStoppedHistory() {
        let liveKeys = Set(allCombinedPorts.map { Self.historyKey(for: $0) })
        let activeSupervised = supervisedProcesses.filter { $0.state == .running || $0.state == .starting }

        var next = preferences
        next.portHistory.removeAll { item in
            if liveKeys.contains(item.id) {
                return false
            }
            let matchesSupervised = activeSupervised.contains { proc in
                matchesSupervisedProcess(proc, historyItem: item)
            }
            return !matchesSupervised
        }
        preferences = next
        persistPreferencesSilently()
    }

    private func matchesSupervisedProcess(_ proc: SupervisedProcess, historyItem: PortHistoryItem) -> Bool {
        guard let itemPort = proc.port, itemPort == historyItem.port else {
            return false
        }
        let procDir = PortHistoryItem.normalizeWorkingDirectory(proc.workspacePath)
        return procDir == historyItem.workingDirectory
            && ProcessTreeResolver.commandsAreEquivalent(proc.command, historyItem.command)
    }

    private func persistPreferencesSilently() {
        do {
            try preferencesStore.save(preferences)
            lastPersistedHistoryDates = Dictionary(
                uniqueKeysWithValues: preferences.portHistory.map { ($0.id, $0.lastSeenAt) }
            )
            hasPendingHistoryPersistence = false
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Popover Filters

    public func setShowDockerItems(_ enabled: Bool) {
        guard preferences.showDockerItems != enabled else { return }
        preferences.showDockerItems = enabled
        persistPreferencesSilently()
    }

    public func setShowRunningOnly(_ enabled: Bool) {
        guard preferences.showRunningOnly != enabled else { return }
        preferences.showRunningOnly = enabled
        persistPreferencesSilently()
    }

    // MARK: - Saved Projects CRUD & mprocs Import/Export

    public var savedProjects: [SavedProject] {
        preferences.savedProjects
    }

    @discardableResult
    public func createSavedProject(name: String, processes: [SavedProjectProcess]) -> SavedProject {
        let now = dateProvider()
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let project = SavedProject(
            name: trimmedName.isEmpty ? "Untitled Project" : trimmedName,
            processes: processes,
            createdAt: now,
            updatedAt: now
        )
        preferences.savedProjects.append(project)
        transitionHostSelectionToSavedProject(project)
        persistPreferencesSilently()
        return project
    }

    public func updateSavedProject(_ project: SavedProject) {
        guard let index = preferences.savedProjects.firstIndex(where: { $0.id == project.id }) else {
            return
        }
        let previous = preferences.savedProjects[index]
        var updated = project
        let trimmedName = updated.name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.name = trimmedName.isEmpty ? "Untitled Project" : trimmedName
        updated.updatedAt = dateProvider()
        preferences.savedProjects[index] = updated

        let updatedByID = Dictionary(uniqueKeysWithValues: updated.processes.map { ($0.id, $0) })
        var staleHintIDs: [UUID] = []
        for oldProc in previous.processes {
            guard let newProc = updatedByID[oldProc.id] else {
                staleHintIDs.append(oldProc.id)
                continue
            }
            let sameDir = PortHistoryItem.normalizeWorkingDirectory(oldProc.workingDirectory)
                == PortHistoryItem.normalizeWorkingDirectory(newProc.workingDirectory)
            let sameCmd = ProcessTreeResolver.commandsAreEquivalent(
                oldProc.command,
                lhsWorkingDirectory: oldProc.workingDirectory,
                newProc.command,
                rhsWorkingDirectory: newProc.workingDirectory
            )
            if !sameDir || !sameCmd {
                staleHintIDs.append(oldProc.id)
            }
        }
        _ = clearAttachmentHints(forProcessIDs: staleHintIDs)
        persistPreferencesSilently()
    }

    public func deleteSavedProject(id: UUID) {
        let removedProcessIDs = preferences.savedProjects.first(where: { $0.id == id })?.processes.map(\.id) ?? []
        let before = preferences.savedProjects.count
        preferences.savedProjects.removeAll { $0.id == id }
        guard preferences.savedProjects.count != before else { return }
        _ = clearAttachmentHints(forProcessIDs: removedProcessIDs)
        preferences.groupExpansionOverrides.removeValue(forKey: RuntimeGroupID.savedProject(id: id).rawValue)
        let remaining = selectedConsoleItems.filter { item in
            item.savedProcessIDs?.projectID != id
        }
        if remaining != selectedConsoleItems {
            selectedConsoleItems = remaining
        }
        persistPreferencesSilently()
    }

    public func addProcess(_ process: SavedProjectProcess, toProjectID projectID: UUID) {
        guard let index = preferences.savedProjects.firstIndex(where: { $0.id == projectID }) else {
            return
        }
        var project = preferences.savedProjects[index]
        if !Self.project(project, containsEquivalentProcess: process) {
            project.processes.append(process)
            project.updatedAt = dateProvider()
            preferences.savedProjects[index] = project
            persistPreferencesSilently()
        }
    }

    private nonisolated static func project(
        _ project: SavedProject,
        containsEquivalentProcess process: SavedProjectProcess
    ) -> Bool {
        let targetDir = PortHistoryItem.normalizeWorkingDirectory(process.workingDirectory)
        return project.processes.contains { existing in
            PortHistoryItem.normalizeWorkingDirectory(existing.workingDirectory) == targetDir
                && ProcessTreeResolver.commandsAreEquivalent(existing.command, process.command)
                && existing.port == process.port
        }
    }

    public nonisolated static func processDefinition(from process: SystemProcess) -> SavedProjectProcess {
        let cwd = PortHistoryItem.normalizeWorkingDirectory(process.workingDirectory) ?? ""
        let cmd = PortHistoryItem.normalizeCommand(process.commandLine ?? process.executablePath) ?? ""
        let trimmedName = process.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = process.listeningPorts.first
        let name: String
        if !trimmedName.isEmpty {
            name = trimmedName
        } else if let port {
            name = "port-\(port)"
        } else {
            name = "pid-\(process.pid)"
        }
        return SavedProjectProcess(
            name: name,
            command: cmd,
            workingDirectory: cwd,
            port: port
        )
    }

    public func resolvedProcessDefinition(forHostPID pid: Int32) -> SavedProjectProcess? {
        let proc = allProcesses.first(where: { $0.pid == pid })
        let matchingPort = hostPorts.first(where: { $0.pid == pid || $0.rootPID == pid })

        if let proc {
            if let matchingPort {
                let overrideCmd = effectiveRestartCommandOverride(for: matchingPort)
                let cmd = PortHistoryItem.normalizeCommand(
                    overrideCmd ?? matchingPort.rootCommand ?? proc.commandLine ?? proc.executablePath
                ) ?? ""
                let cwd = PortHistoryItem.normalizeWorkingDirectory(
                    matchingPort.rootWorkingDirectory
                        ?? matchingPort.workingDirectory
                        ?? proc.workingDirectory
                        ?? matchingPort.workspaceID
                ) ?? ""
                let trimmedName = proc.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let portName = matchingPort.processName.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedName: String
                if !portName.isEmpty && (trimmedName.isEmpty || trimmedName.lowercased() == "node") {
                    resolvedName = portName
                } else {
                    resolvedName = trimmedName.isEmpty ? portName : trimmedName
                }
                let port = proc.listeningPorts.first ?? matchingPort.port
                return SavedProjectProcess(
                    name: resolvedName,
                    command: cmd,
                    workingDirectory: cwd,
                    port: port
                )
            }
            return Self.processDefinition(from: proc)
        }

        if let matchingPort {
            return Self.processDefinition(from: matchingPort)
        }
        return nil
    }

    @discardableResult
    public func createSavedProject(fromHostProcesses processes: [SystemProcess], name: String? = nil) -> SavedProject {
        var built: [SavedProjectProcess] = []
        for proc in processes {
            let candidate = resolvedProcessDefinition(forHostPID: proc.pid) ?? Self.processDefinition(from: proc)
            let targetDir = PortHistoryItem.normalizeWorkingDirectory(candidate.workingDirectory)
            let duplicate = built.contains { existing in
                PortHistoryItem.normalizeWorkingDirectory(existing.workingDirectory) == targetDir
                    && ProcessTreeResolver.commandsAreEquivalent(existing.command, candidate.command)
                    && existing.port == candidate.port
            }
            if !duplicate {
                built.append(candidate)
            }
        }

        let explicitName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName: String
        if let explicitName, !explicitName.isEmpty {
            resolvedName = explicitName
        } else if let firstDir = built.first(where: { !$0.workingDirectory.isEmpty })?.workingDirectory {
            let folderName = URL(fileURLWithPath: firstDir).lastPathComponent
            resolvedName = (folderName.isEmpty || folderName == "/")
                ? (built.first?.name ?? "New Project")
                : folderName
        } else {
            resolvedName = built.first?.name ?? "New Project"
        }

        return createSavedProject(name: resolvedName, processes: built)
    }

    public func addHostProcesses(_ processes: [SystemProcess], toProjectID projectID: UUID) {
        guard let index = preferences.savedProjects.firstIndex(where: { $0.id == projectID }) else {
            return
        }
        var project = preferences.savedProjects[index]
        var addedAny = false
        for proc in processes {
            let candidate = resolvedProcessDefinition(forHostPID: proc.pid) ?? Self.processDefinition(from: proc)
            if !Self.project(project, containsEquivalentProcess: candidate) {
                project.processes.append(candidate)
                addedAny = true
            }
        }
        guard addedAny else { return }
        project.updatedAt = dateProvider()
        preferences.savedProjects[index] = project
        transitionHostSelectionToSavedProject(project)
        persistPreferencesSilently()
    }

    private func transitionHostSelectionToSavedProject(_ project: SavedProject) {
        let hasHostSelection = selectedConsoleItems.contains {
            if case .hostProcess = $0 { return true }
            return false
        }
        guard hasHostSelection else { return }

        var updated = Set<ConsoleSidebarItem>()
        var changed = false
        for item in selectedConsoleItems {
            guard case let .hostProcess(pid) = item,
                  let hostProc = resolveHostProcess(pid: pid) else {
                updated.insert(item)
                continue
            }
            if let matchedProc = project.processes.first(where: { proc in
                if let livePort = matchingLivePort(for: proc),
                   livePort.source == .hostProcess,
                   livePort.pid == pid || livePort.rootPID == pid {
                    return true
                }
                if let sup = matchingSupervisedProcess(for: proc),
                   sup.state == .running || sup.state == .starting,
                   sup.pid == pid {
                    return true
                }
                return Self.savedProcess(proc, matchesSystemProcess: hostProc)
            }) {
                updated.insert(.savedProcess(projectID: project.id, processID: matchedProc.id))
                changed = true
            } else {
                updated.insert(item)
            }
        }
        if changed {
            selectedConsoleItems = updated
        }
    }

    public func moveSavedProcesses<S: Sequence>(
        _ items: S,
        toProjectID targetProjectID: UUID,
        beforeProcessID: UUID? = nil
    ) where S.Element == ConsoleSidebarItem {
        guard preferences.savedProjects.contains(where: { $0.id == targetProjectID }) else {
            return
        }

        var refsToMove: [(projectID: UUID, processID: UUID)] = []
        var seenIDs = Set<UUID>()
        for item in items {
            guard let ref = item.savedProcessIDs,
                  ref.projectID != targetProjectID,
                  seenIDs.insert(ref.processID).inserted else {
                continue
            }
            refsToMove.append(ref)
        }
        guard !refsToMove.isEmpty else { return }

        let now = dateProvider()
        var extracted: [SavedProjectProcess] = []
        var movedPairs: [(oldProjectID: UUID, processID: UUID)] = []

        for ref in refsToMove {
            guard let srcIdx = preferences.savedProjects.firstIndex(where: { $0.id == ref.projectID }),
                  let procIdx = preferences.savedProjects[srcIdx].processes.firstIndex(where: { $0.id == ref.processID }) else {
                continue
            }
            let proc = preferences.savedProjects[srcIdx].processes.remove(at: procIdx)
            preferences.savedProjects[srcIdx].updatedAt = now
            extracted.append(proc)
            movedPairs.append((oldProjectID: ref.projectID, processID: ref.processID))
        }

        guard !extracted.isEmpty,
              let targetIdx = preferences.savedProjects.firstIndex(where: { $0.id == targetProjectID }) else {
            return
        }

        var targetProject = preferences.savedProjects[targetIdx]
        var toInsert: [SavedProjectProcess] = []
        for proc in extracted where !Self.project(targetProject, containsEquivalentProcess: proc) {
            toInsert.append(proc)
        }

        if let beforeProcessID,
           let insertIdx = targetProject.processes.firstIndex(where: { $0.id == beforeProcessID }) {
            targetProject.processes.insert(contentsOf: toInsert, at: insertIdx)
        } else {
            targetProject.processes.append(contentsOf: toInsert)
        }
        targetProject.updatedAt = now
        preferences.savedProjects[targetIdx] = targetProject

        var updatedSelection = selectedConsoleItems
        var selectionChanged = false
        for pair in movedPairs {
            let oldItem = ConsoleSidebarItem.savedProcess(projectID: pair.oldProjectID, processID: pair.processID)
            if updatedSelection.remove(oldItem) != nil {
                if toInsert.contains(where: { $0.id == pair.processID }) {
                    updatedSelection.insert(.savedProcess(projectID: targetProjectID, processID: pair.processID))
                }
                selectionChanged = true
            }
        }
        if selectionChanged {
            selectedConsoleItems = updatedSelection
        }

        persistPreferencesSilently()
    }

    public func reorderSavedProcess(
        id processID: UUID,
        inProjectID projectID: UUID,
        beforeProcessID targetProcessID: UUID?
    ) {
        guard targetProcessID != processID,
              let projectIdx = preferences.savedProjects.firstIndex(where: { $0.id == projectID }),
              let sourceIdx = preferences.savedProjects[projectIdx].processes.firstIndex(where: { $0.id == processID }) else {
            return
        }

        var project = preferences.savedProjects[projectIdx]
        let moving = project.processes.remove(at: sourceIdx)

        if let targetProcessID,
           let destIdx = project.processes.firstIndex(where: { $0.id == targetProcessID }) {
            project.processes.insert(moving, at: destIdx)
        } else {
            project.processes.append(moving)
        }

        project.updatedAt = dateProvider()
        preferences.savedProjects[projectIdx] = project
        persistPreferencesSilently()
    }

    public func removeSavedProcesses<S: Sequence>(_ items: S) where S.Element == ConsoleSidebarItem {
        var idsByProject: [UUID: Set<UUID>] = [:]
        for item in items {
            if let ref = item.savedProcessIDs {
                idsByProject[ref.projectID, default: []].insert(ref.processID)
            }
        }
        guard !idsByProject.isEmpty else { return }

        let now = dateProvider()
        var didModify = false
        for (projectID, processIDs) in idsByProject {
            guard let idx = preferences.savedProjects.firstIndex(where: { $0.id == projectID }) else { continue }
            let before = preferences.savedProjects[idx].processes.count
            preferences.savedProjects[idx].processes.removeAll { processIDs.contains($0.id) }
            if preferences.savedProjects[idx].processes.count != before {
                preferences.savedProjects[idx].updatedAt = now
                didModify = true
            }
        }
        guard didModify else { return }

        let removedIDs = idsByProject.values.flatMap { $0 }
        _ = clearAttachmentHints(forProcessIDs: removedIDs)

        let remaining = selectedConsoleItems.filter { item in
            guard let ref = item.savedProcessIDs else { return true }
            return !(idsByProject[ref.projectID]?.contains(ref.processID) ?? false)
        }
        if remaining != selectedConsoleItems {
            selectedConsoleItems = remaining
        }
        persistPreferencesSilently()
    }

    public func openCreateProjectEditor(fromHostProcesses processes: [SystemProcess]) {
        var drafts: [SavedProjectProcessDraft] = []
        var seen = Set<String>()
        for proc in processes {
            let def = resolvedProcessDefinition(forHostPID: proc.pid) ?? Self.processDefinition(from: proc)
            let key = "\(def.workingDirectory)::\(def.port.map(String.init) ?? "")::\(def.command)"
            if seen.insert(key).inserted {
                drafts.append(SavedProjectProcessDraft(from: def))
            }
        }
        var draft = SavedProjectEditorDraft()
        if let firstDir = drafts.first(where: { !$0.workingDirectory.isEmpty })?.workingDirectory {
            let folderName = URL(fileURLWithPath: firstDir).lastPathComponent
            if !folderName.isEmpty && folderName != "/" {
                draft.name = folderName
            }
        }
        if !drafts.isEmpty {
            draft.processes = drafts
        }
        activeSavedProjectDraft = draft
    }

    public func openEditProject(id: UUID, activateConsole: Bool = false) {
        guard let project = preferences.savedProjects.first(where: { $0.id == id }) else {
            return
        }
        activeSavedProjectDraft = SavedProjectEditorDraft(existingProject: project)
        if activateConsole {
            openConsoleWindow()
        }
    }

    public func openEditSavedProcess(projectID: UUID, processID: UUID, activateConsole: Bool = false) {
        guard let project = preferences.savedProjects.first(where: { $0.id == projectID }),
              project.processes.contains(where: { $0.id == processID }) else {
            return
        }
        activeSavedProjectDraft = SavedProjectEditorDraft(
            existingProject: project,
            editingProcessID: processID,
            isSingleProcessMode: true
        )
        if activateConsole {
            openConsoleWindow()
        }
    }

    public nonisolated static func processDefinition(from port: ListeningPort) -> SavedProjectProcess {
        let cwd = PortHistoryItem.normalizeWorkingDirectory(
            port.rootWorkingDirectory ?? port.workingDirectory ?? port.workspaceID
        ) ?? ""
        let cmd = PortHistoryItem.normalizeCommand(port.rootCommand) ?? ""
        let name = port.processName.trimmingCharacters(in: .whitespacesAndNewlines)
        return SavedProjectProcess(
            name: name.isEmpty ? "port-\(port.port)" : name,
            command: cmd,
            workingDirectory: cwd,
            port: port.port
        )
    }

    public nonisolated static func processDefinition(from item: PortHistoryItem) -> SavedProjectProcess {
        let name = item.processName.trimmingCharacters(in: .whitespacesAndNewlines)
        return SavedProjectProcess(
            name: name.isEmpty ? "port-\(item.port)" : name,
            command: item.command ?? "",
            workingDirectory: item.workingDirectory ?? "",
            port: item.port
        )
    }

    @discardableResult
    public func savePortAsProject(_ port: ListeningPort, name: String? = nil) -> SavedProject {
        let def = Self.processDefinition(from: port)
        let defaultName: String
        if let dir = def.workingDirectory.isEmpty ? nil : def.workingDirectory {
            let folderName = URL(fileURLWithPath: dir).lastPathComponent
            defaultName = folderName.isEmpty || folderName == "/" ? def.name : folderName
        } else {
            defaultName = def.name
        }
        let resolvedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        return createSavedProject(
            name: (resolvedName?.isEmpty == false ? resolvedName! : defaultName),
            processes: [def]
        )
    }

    @discardableResult
    public func saveHistoryItemAsProject(_ item: PortHistoryItem, name: String? = nil) -> SavedProject {
        let def = Self.processDefinition(from: item)
        let defaultName: String
        if let dir = item.workingDirectory, !dir.isEmpty {
            let folderName = URL(fileURLWithPath: dir).lastPathComponent
            defaultName = folderName.isEmpty || folderName == "/" ? def.name : folderName
        } else {
            defaultName = def.name
        }
        let resolvedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        return createSavedProject(
            name: (resolvedName?.isEmpty == false ? resolvedName! : defaultName),
            processes: [def]
        )
    }

    @discardableResult
    public func saveHistoryRowAsProject(_ row: HistoryRowProjection, name: String? = nil) -> SavedProject {
        if let item = row.historyItem {
            return saveHistoryItemAsProject(item, name: name)
        }
        if let port = row.livePort {
            return savePortAsProject(port, name: name)
        }
        let def = SavedProjectProcess(
            name: row.processName,
            command: row.command ?? "",
            workingDirectory: row.workingDirectory ?? "",
            port: row.port
        )
        return createSavedProject(name: name ?? row.processName, processes: [def])
    }

    public func addHistoryRow(_ row: HistoryRowProjection, toProjectID projectID: UUID) {
        if let item = row.historyItem {
            addProcess(Self.processDefinition(from: item), toProjectID: projectID)
        } else if let port = row.livePort {
            addProcess(Self.processDefinition(from: port), toProjectID: projectID)
        } else {
            let def = SavedProjectProcess(
                name: row.processName,
                command: row.command ?? "",
                workingDirectory: row.workingDirectory ?? "",
                port: row.port
            )
            addProcess(def, toProjectID: projectID)
        }
    }

    @discardableResult
    public func importSavedProject(fromMprocsURL url: URL, projectName: String? = nil) throws -> SavedProject {
        let imported = try MprocsConfigCodec.importProject(from: url, projectName: projectName)
        let now = dateProvider()
        let saved = SavedProject(
            id: imported.id,
            name: imported.name,
            processes: imported.processes,
            createdAt: now,
            updatedAt: now
        )
        preferences.savedProjects.append(saved)
        persistPreferencesSilently()
        return saved
    }

    public func exportSavedProject(id: UUID, toMprocsURL url: URL) throws {
        guard let project = preferences.savedProjects.first(where: { $0.id == id }) else {
            return
        }
        try MprocsConfigCodec.exportProject(project, to: url)
    }

    // MARK: - Saved Project & History Matching + Supervision

    private nonisolated static func workingDirectory(_ procDir: String, contains candidateDir: String) -> Bool {
        candidateDir == procDir || candidateDir.hasPrefix(procDir + "/")
    }

    private nonisolated static func ancestorChain(
        startingAtPID pid: Int32,
        rawByPID: [Int32: RawProcessInfo]
    ) -> [RawProcessInfo] {
        guard pid > 1, !rawByPID.isEmpty else { return [] }
        var chain: [RawProcessInfo] = []
        var visited = Set<Int32>()
        var cursor = pid
        for _ in 0..<16 {
            guard cursor > 1, visited.insert(cursor).inserted, let info = rawByPID[cursor] else {
                break
            }
            chain.append(info)
            if info.ppid == cursor { break }
            cursor = info.ppid
        }
        return chain
    }

    private nonisolated static func rawCommand(
        _ rawCmd: String?,
        workingDirectory candidateDir: String?,
        matchesSavedCommand savedCmd: String,
        savedWorkingDirectory savedDir: String
    ) -> Bool {
        guard let rawCmd else { return false }
        if ProcessTreeResolver.commandsAreEquivalent(
            savedCmd,
            lhsWorkingDirectory: savedDir,
            rawCmd,
            rhsWorkingDirectory: candidateDir
        ) {
            return true
        }
        let unwrapped = ProcessTreeResolver.unwrapShellCommandWrapper(rawCmd)
        if unwrapped != rawCmd {
            return ProcessTreeResolver.commandsAreEquivalent(
                savedCmd,
                lhsWorkingDirectory: savedDir,
                unwrapped,
                rhsWorkingDirectory: candidateDir
            )
        }
        return false
    }

    public nonisolated static func savedProcess(
        _ process: SavedProjectProcess,
        matchesPort port: ListeningPort
    ) -> Bool {
        savedProcess(process, matchesPort: port, rawByPID: [:])
    }

    private nonisolated static func savedProcess(
        _ process: SavedProjectProcess,
        matchesPort port: ListeningPort,
        rawByPID: [Int32: RawProcessInfo]
    ) -> Bool {
        let procDir = PortHistoryItem.normalizeWorkingDirectory(process.workingDirectory)
        let portDir = PortHistoryItem.normalizeWorkingDirectory(
            port.rootWorkingDirectory ?? port.workingDirectory ?? port.workspaceID
        )
        guard let procDir, let portDir, workingDirectory(procDir, contains: portDir) else {
            return false
        }
        if let expectedPort = process.port, expectedPort == port.port {
            return true
        }
        if rawCommand(
            port.rootCommand,
            workingDirectory: portDir,
            matchesSavedCommand: process.command,
            savedWorkingDirectory: procDir
        ) {
            return true
        }
        if port.source == .hostProcess && !rawByPID.isEmpty {
            var seenAncestors = Set<Int32>()
            for seedPID in [port.rootPID, port.pid].compactMap({ $0 }) where seedPID > 1 {
                for anc in ancestorChain(startingAtPID: seedPID, rawByPID: rawByPID) {
                    guard seenAncestors.insert(anc.pid).inserted else { continue }
                    let ancDir = PortHistoryItem.normalizeWorkingDirectory(anc.workingDirectory) ?? portDir
                    guard workingDirectory(procDir, contains: ancDir) else { continue }
                    if rawCommand(
                        anc.commandLine ?? anc.executablePath,
                        workingDirectory: ancDir,
                        matchesSavedCommand: process.command,
                        savedWorkingDirectory: procDir
                    ) {
                        return true
                    }
                }
            }
        }
        return false
    }

    public nonisolated static func savedProcess(
        _ process: SavedProjectProcess,
        matchesHistoryItem item: PortHistoryItem
    ) -> Bool {
        let procDir = PortHistoryItem.normalizeWorkingDirectory(process.workingDirectory)
        let itemDir = PortHistoryItem.normalizeWorkingDirectory(item.workingDirectory)
        guard let procDir, let itemDir, procDir == itemDir else {
            return false
        }
        if let expectedPort = process.port, expectedPort == item.port {
            return true
        }
        if ProcessTreeResolver.commandsAreEquivalent(process.command, item.command) {
            return true
        }
        return false
    }

    public nonisolated static func savedProcess(
        _ process: SavedProjectProcess,
        matchesSupervised supervised: SupervisedProcess
    ) -> Bool {
        let procDir = PortHistoryItem.normalizeWorkingDirectory(process.workingDirectory)
        let supDir = PortHistoryItem.normalizeWorkingDirectory(supervised.workspacePath)
        guard let procDir, let supDir, procDir == supDir else {
            return false
        }
        if let expectedPort = process.port, let supPort = supervised.port, expectedPort == supPort {
            return true
        }
        if ProcessTreeResolver.commandsAreEquivalent(process.command, supervised.command) {
            return true
        }
        return false
    }

    public nonisolated static func savedProcess(
        _ process: SavedProjectProcess,
        matchesSystemProcess sysProc: SystemProcess
    ) -> Bool {
        savedProcess(process, matchesSystemProcess: sysProc, rawByPID: [:])
    }

    private nonisolated static func savedProcess(
        _ process: SavedProjectProcess,
        matchesSystemProcess sysProc: SystemProcess,
        rawByPID: [Int32: RawProcessInfo]
    ) -> Bool {
        let procDir = PortHistoryItem.normalizeWorkingDirectory(process.workingDirectory)
        let sysDir = PortHistoryItem.normalizeWorkingDirectory(sysProc.workingDirectory)
        guard let procDir, let sysDir, workingDirectory(procDir, contains: sysDir) else {
            return false
        }
        if let expectedPort = process.port, sysProc.listeningPorts.contains(expectedPort) {
            return true
        }
        if rawCommand(
            sysProc.commandLine ?? sysProc.executablePath,
            workingDirectory: sysDir,
            matchesSavedCommand: process.command,
            savedWorkingDirectory: procDir
        ) {
            return true
        }
        if !rawByPID.isEmpty {
            for anc in ancestorChain(startingAtPID: sysProc.pid, rawByPID: rawByPID) where anc.pid != sysProc.pid {
                let ancDir = PortHistoryItem.normalizeWorkingDirectory(anc.workingDirectory) ?? sysDir
                guard workingDirectory(procDir, contains: ancDir) else { continue }
                if rawCommand(
                    anc.commandLine ?? anc.executablePath,
                    workingDirectory: ancDir,
                    matchesSavedCommand: process.command,
                    savedWorkingDirectory: procDir
                ) {
                    return true
                }
            }
        }
        return false
    }

    private func validatedHintRawProcess(
        for process: SavedProjectProcess,
        currentUID: UInt32 = getuid()
    ) -> (hint: SavedProcessAttachmentHint, raw: RawProcessInfo)? {
        guard let hint = preferences.savedProcessAttachmentHints[process.id.uuidString],
              let savedDir = PortHistoryItem.normalizeWorkingDirectory(process.workingDirectory),
              let hintDir = PortHistoryItem.normalizeWorkingDirectory(hint.workingDirectory),
              savedDir == hintDir,
              ProcessTreeResolver.commandsAreEquivalent(
                  process.command,
                  lhsWorkingDirectory: savedDir,
                  hint.command,
                  rhsWorkingDirectory: hintDir
              ) else {
            return nil
        }

        let candidatePIDs = [hint.rootPID, hint.pid].compactMap { $0 }.filter { $0 > 1 }
        var seen = Set<Int32>()
        for pid in candidatePIDs where seen.insert(pid).inserted {
            guard let raw = rawProcessSnapshotByPID[pid] else { continue }
            guard currentUID == 0 || raw.uid == currentUID else { continue }

            if let hintStart = hint.processStartTimeMicros, let rawStart = raw.startTimeMicros {
                let diff = hintStart > rawStart ? (hintStart - rawStart) : (rawStart - hintStart)
                guard diff <= 2_000_000 else { continue }
            }

            if let rawDir = PortHistoryItem.normalizeWorkingDirectory(raw.workingDirectory) {
                guard Self.workingDirectory(savedDir, contains: rawDir) else { continue }
            }

            let pgidMatches = (hint.pgid > 1 && raw.pgid == hint.pgid)
            let cmdMatches = Self.rawCommand(
                raw.commandLine ?? raw.executablePath,
                workingDirectory: raw.workingDirectory ?? savedDir,
                matchesSavedCommand: process.command,
                savedWorkingDirectory: savedDir
            )
            let portMatches = process.port.map { expected in
                hostPorts.contains { ($0.pid == raw.pid || $0.rootPID == raw.pid) && $0.port == expected }
            } ?? false

            let hasBothStartTimes = (hint.processStartTimeMicros != nil && raw.startTimeMicros != nil)
            if hasBothStartTimes {
                if pgidMatches || cmdMatches || portMatches || raw.workingDirectory != nil {
                    return (hint, raw)
                }
            } else if (pgidMatches && (raw.workingDirectory != nil || cmdMatches || portMatches))
                        || cmdMatches
                        || portMatches {
                return (hint, raw)
            }
        }
        return nil
    }

    private func systemProcess(from raw: RawProcessInfo, supervisors: [SupervisedProcess]? = nil) -> SystemProcess {
        let ports = hostPorts
            .filter { $0.source == .hostProcess && ($0.pid == raw.pid || $0.rootPID == raw.pid) }
            .map(\.port)
        let uniquePorts = Array(Set(ports)).sorted()
        let derivedName = raw.commandLine.flatMap { ProcessTreeResolver.displayName(forCommand: $0) }
        let name = (derivedName?.isEmpty == false && ProcessTreeResolver.isWorkspaceShellScriptCommand(raw.commandLine))
            ? derivedName!
            : raw.name
        let supervisorPool = supervisors ?? supervisedLifecycleSummaries
        return SystemProcess(
            pid: raw.pid,
            ppid: raw.ppid,
            pgid: raw.pgid,
            uid: raw.uid,
            name: name,
            executablePath: raw.executablePath,
            commandLine: raw.commandLine,
            workingDirectory: raw.workingDirectory,
            cpuPercent: 0,
            memoryBytes: raw.memoryBytes,
            listeningPorts: uniquePorts,
            isSupervised: supervisorPool.contains {
                $0.pid == raw.pid && ($0.state == .running || $0.state == .starting)
            }
        )
    }

    private func isPID(_ pid: Int32, descendantOfAny seeds: [Int32?]) -> Bool {
        let seedSet = Set(seeds.compactMap { $0 }.filter { $0 > 1 })
        guard !seedSet.isEmpty, pid > 1 else { return false }
        if seedSet.contains(pid) { return true }
        for anc in Self.ancestorChain(startingAtPID: pid, rawByPID: rawProcessSnapshotByPID) {
            if seedSet.contains(anc.pid) {
                return true
            }
        }
        return false
    }

    @discardableResult
    private func recordAttachmentHint(
        for process: SavedProjectProcess,
        pid: Int32,
        rootPID: Int32?,
        pgid: Int32,
        startTimeMicros: UInt64?
    ) -> Bool {
        guard pid > 1 else { return false }
        let key = process.id.uuidString
        let effectiveRoot = (rootPID ?? 0) > 1 ? rootPID : pid
        let next = SavedProcessAttachmentHint(
            pid: pid,
            rootPID: effectiveRoot,
            pgid: pgid > 1 ? pgid : pid,
            processStartTimeMicros: startTimeMicros,
            workingDirectory: process.workingDirectory,
            command: process.command,
            updatedAt: dateProvider()
        )
        if let existing = preferences.savedProcessAttachmentHints[key],
           existing.pid == next.pid,
           existing.rootPID == next.rootPID,
           existing.pgid == next.pgid,
           existing.processStartTimeMicros == next.processStartTimeMicros,
           existing.workingDirectory == next.workingDirectory,
           existing.command == next.command {
            return false
        }
        preferences.savedProcessAttachmentHints[key] = next
        return true
    }

    @discardableResult
    private func clearAttachmentHints<S: Sequence>(forProcessIDs ids: S) -> Bool where S.Element == UUID {
        var changed = false
        for id in ids {
            if preferences.savedProcessAttachmentHints.removeValue(forKey: id.uuidString) != nil {
                changed = true
            }
        }
        return changed
    }

    private func recordLaunchHint(for process: SavedProjectProcess, supervised: SupervisedProcess) {
        guard let pid = supervised.pid, pid > 1 else { return }
        let inspected = portProbe.inspectProcess(pid: pid)
        if let inspected {
            rawProcessSnapshotByPID[pid] = inspected
        }
        let pgid = supervised.pgid ?? inspected?.pgid ?? pid
        if recordAttachmentHint(
            for: process,
            pid: pid,
            rootPID: pid,
            pgid: pgid,
            startTimeMicros: inspected?.startTimeMicros
        ) {
            persistPreferencesSilently()
        }
    }

    private func reconcileSavedProcessAttachmentHints(using snapshotMap: [Int32: RawProcessInfo]) {
        let allSaved = preferences.savedProjects.flatMap(\.processes)
        let validKeys = Set(allSaved.map { $0.id.uuidString })
        var didChange = false

        for key in Array(preferences.savedProcessAttachmentHints.keys) where !validKeys.contains(key) {
            preferences.savedProcessAttachmentHints.removeValue(forKey: key)
            didChange = true
        }

        for proc in allSaved {
            if busySavedProcessIDs.contains(proc.id) {
                continue
            }
            let activeSup = matchingSupervisedProcess(for: proc).flatMap { sup in
                (sup.state == .running || sup.state == .starting) ? sup : nil
            }
            let livePort = matchingLivePort(for: proc).flatMap { $0.source == .hostProcess ? $0 : nil }
            let liveProc = matchingLiveProcess(for: proc)

            if activeSup != nil || livePort != nil || liveProc != nil {
                let targetPID = activeSup?.pid
                    ?? livePort?.rootPID
                    ?? liveProc?.pid
                    ?? livePort?.pid
                if let targetPID, targetPID > 1 {
                    let info = snapshotMap[targetPID] ?? portProbe.inspectProcess(pid: targetPID)
                    if let info {
                        rawProcessSnapshotByPID[targetPID] = info
                    }
                    let leafPID = (livePort?.pid ?? 0) > 1 ? livePort!.pid : targetPID
                    let pgid = activeSup?.pgid ?? livePort?.pgid ?? info?.pgid ?? targetPID
                    if recordAttachmentHint(
                        for: proc,
                        pid: leafPID,
                        rootPID: targetPID,
                        pgid: pgid,
                        startTimeMicros: info?.startTimeMicros
                    ) {
                        didChange = true
                    }
                }
            } else if preferences.savedProcessAttachmentHints[proc.id.uuidString] != nil {
                preferences.savedProcessAttachmentHints.removeValue(forKey: proc.id.uuidString)
                didChange = true
            }
        }

        if didChange {
            persistPreferencesSilently()
        }
    }

    public func matchingLiveProcess(for process: SavedProjectProcess) -> SystemProcess? {
        matchingLiveProcess(for: process, supervisors: supervisedProcesses)
    }

    private func matchingLiveProcess(for process: SavedProjectProcess, supervisors: [SupervisedProcess]) -> SystemProcess? {
        if let sup = matchingSupervisedProcess(for: process, supervisors: supervisors),
           sup.state == .running || sup.state == .starting,
           let pid = sup.pid,
           pid > 0 {
            if let matched = processTopologyIndex.processByPID[pid] {
                return matched
            }
            if let raw = rawProcessSnapshotByPID[pid] {
                return systemProcess(from: raw, supervisors: supervisors)
            }
        }
        if let livePort = matchingLivePort(for: process, supervisors: supervisors),
           livePort.source == .hostProcess {
            if let rootPID = livePort.rootPID,
               rootPID > 0 {
                if let matchedRoot = processTopologyIndex.processByPID[rootPID] {
                    return matchedRoot
                }
                if let rawRoot = rawProcessSnapshotByPID[rootPID] {
                    return systemProcess(from: rawRoot, supervisors: supervisors)
                }
            }
            if livePort.pid > 0 {
                if let matched = processTopologyIndex.processByPID[livePort.pid] {
                    return matched
                }
                if let rawLeaf = rawProcessSnapshotByPID[livePort.pid] {
                    return systemProcess(from: rawLeaf, supervisors: supervisors)
                }
            }
        }
        if let hintMatch = validatedHintRawProcess(for: process) {
            if let matched = processTopologyIndex.processByPID[hintMatch.raw.pid] {
                return matched
            }
            return systemProcess(from: hintMatch.raw, supervisors: supervisors)
        }
        let candidates = allProcesses.filter {
            Self.savedProcess(process, matchesSystemProcess: $0, rawByPID: rawProcessSnapshotByPID)
        }
        guard !candidates.isEmpty else { return nil }
        let procCmd = PortHistoryItem.normalizeCommand(process.command)
        if let exactBoth = candidates.first(where: { candidate in
            guard let expectedPort = process.port, candidate.listeningPorts.contains(expectedPort) else {
                return false
            }
            return procCmd != nil && Self.rawCommand(
                candidate.commandLine ?? candidate.executablePath,
                workingDirectory: candidate.workingDirectory,
                matchesSavedCommand: process.command,
                savedWorkingDirectory: process.workingDirectory
            )
        }) {
            return exactBoth
        }
        if let portMatch = candidates.first(where: { candidate in
            guard let expectedPort = process.port else { return false }
            return candidate.listeningPorts.contains(expectedPort)
        }) {
            return portMatch
        }
        return candidates.first
    }

    private var processTopologyIndex: ProcessTopologyIndex {
        if let cached = cachedProcessTopologyIndex, cached.version == processGraphVersion {
            return cached
        }
        var childrenByPPID: [Int32: [Int32]] = [:]
        childrenByPPID.reserveCapacity(allProcesses.count + rawProcessSnapshotByPID.count)
        var pidsByPGID: [Int32: [Int32]] = [:]
        pidsByPGID.reserveCapacity(allProcesses.count / 2 + 8)
        var processByPID: [Int32: SystemProcess] = [:]
        processByPID.reserveCapacity(allProcesses.count)

        for proc in allProcesses {
            processByPID[proc.pid] = proc
            if proc.ppid > 1 {
                childrenByPPID[proc.ppid, default: []].append(proc.pid)
            }
            if proc.pgid > 1 {
                pidsByPGID[proc.pgid, default: []].append(proc.pid)
            }
        }

        for (pid, info) in rawProcessSnapshotByPID {
            if info.ppid > 1 {
                if let existing = processByPID[pid] {
                    if existing.ppid != info.ppid {
                        childrenByPPID[info.ppid, default: []].append(pid)
                    }
                } else {
                    childrenByPPID[info.ppid, default: []].append(pid)
                }
            }
            if info.pgid > 1 {
                pidsByPGID[info.pgid, default: []].append(pid)
            }
        }

        for port in hostPorts where port.pid > 0 {
            if port.ppid > 1 {
                childrenByPPID[port.ppid, default: []].append(port.pid)
            }
            if let rootPID = port.rootPID, rootPID > 0, rootPID != port.pid {
                childrenByPPID[rootPID, default: []].append(port.pid)
                if port.ppid > 1, port.ppid != rootPID {
                    childrenByPPID[port.ppid, default: []].append(rootPID)
                }
            }
            if port.pgid > 1 {
                pidsByPGID[port.pgid, default: []].append(port.pid)
                if let rootPID = port.rootPID, rootPID > 0, rootPID != port.pid {
                    pidsByPGID[port.pgid, default: []].append(rootPID)
                }
            }
        }

        let built = ProcessTopologyIndex(
            version: processGraphVersion,
            childrenByPPID: childrenByPPID,
            pidsByPGID: pidsByPGID,
            processByPID: processByPID
        )
        cachedProcessTopologyIndex = built
        return built
    }

    private func supervisedTreePIDs(for sup: SupervisedProcess) -> Set<Int32> {
        let index = processTopologyIndex
        var pids = Set<Int32>()
        var queue: [Int32] = []
        if let supPID = sup.pid, supPID > 0, pids.insert(supPID).inserted {
            queue.append(supPID)
        }
        if let supPGID = sup.pgid, supPGID > 1 {
            for pid in index.pidsByPGID[supPGID] ?? [] where pid > 0 {
                if pids.insert(pid).inserted {
                    queue.append(pid)
                }
            }
        }
        var head = 0
        while head < queue.count {
            let current = queue[head]
            head += 1
            for child in index.childrenByPPID[current] ?? [] where child > 0 {
                if pids.insert(child).inserted {
                    queue.append(child)
                }
            }
        }
        return pids
    }

    private func port(
        _ port: ListeningPort,
        belongsToSupervised sup: SupervisedProcess,
        treePIDs: Set<Int32>? = nil
    ) -> Bool {
        guard sup.state == .running || sup.state == .starting,
              port.source == .hostProcess else {
            return false
        }
        if let supPID = sup.pid, supPID > 0, (port.pid == supPID || port.rootPID == supPID) {
            return true
        }
        if let supPGID = sup.pgid, supPGID > 1, port.pgid == supPGID {
            return true
        }
        let resolvedTreePIDs = treePIDs ?? supervisedTreePIDs(for: sup)
        return resolvedTreePIDs.contains(port.pid) || (port.rootPID.map(resolvedTreePIDs.contains) == true)
    }

    public func matchingLivePorts(for process: SavedProjectProcess) -> [ListeningPort] {
        matchingLivePorts(for: process, supervisors: supervisedProcesses)
    }

    private func matchingLivePorts(for process: SavedProjectProcess, supervisors: [SupervisedProcess]) -> [ListeningPort] {
        let activeSup = matchingSupervisedProcess(for: process, supervisors: supervisors).flatMap { sup in
            (sup.state == .running || sup.state == .starting) ? sup : nil
        }
        let activeSupTreePIDs = activeSup.map { supervisedTreePIDs(for: $0) }
        let hintMatch = validatedHintRawProcess(for: process)
        return allCombinedPorts.filter { port in
            if let activeSup, self.port(port, belongsToSupervised: activeSup, treePIDs: activeSupTreePIDs) {
                return true
            }
            if Self.savedProcess(process, matchesPort: port, rawByPID: rawProcessSnapshotByPID) {
                return true
            }
            if let hintMatch, port.source == .hostProcess {
                if port.pid == hintMatch.raw.pid || port.rootPID == hintMatch.raw.pid {
                    return true
                }
                if hintMatch.hint.pgid > 1 && port.pgid == hintMatch.hint.pgid {
                    return true
                }
                if isPID(port.pid, descendantOfAny: [hintMatch.raw.pid, hintMatch.hint.pid, hintMatch.hint.rootPID]) {
                    return true
                }
            }
            return false
        }
    }

    private func savedProjectOwnedPortIDs() -> Set<String> {
        let allSaved = preferences.savedProjects.flatMap(\.processes)
        guard !allSaved.isEmpty else { return [] }
        var owned = Set<String>()
        for saved in allSaved {
            for port in matchingLivePorts(for: saved) {
                owned.insert(port.id)
            }
        }
        return owned
    }

    private func savedProjectOwnedPIDs() -> Set<Int32> {
        let allSaved = preferences.savedProjects.flatMap(\.processes)
        guard !allSaved.isEmpty else { return [] }

        let index = processTopologyIndex
        let supervisors = supervisedLifecycleSummaries
        var owned = Set<Int32>()
        var ownedPGIDs = Set<Int32>()

        for saved in allSaved {
            if let sup = matchingSupervisedProcess(for: saved, supervisors: supervisors),
               sup.state == .running || sup.state == .starting {
                owned.formUnion(supervisedTreePIDs(for: sup))
                if let pgid = sup.pgid, pgid > 1 {
                    ownedPGIDs.insert(pgid)
                }
            }
            if let hintMatch = validatedHintRawProcess(for: saved) {
                if hintMatch.raw.pid > 1 { owned.insert(hintMatch.raw.pid) }
                if hintMatch.hint.pid > 1 { owned.insert(hintMatch.hint.pid) }
                if let rootPID = hintMatch.hint.rootPID, rootPID > 1 { owned.insert(rootPID) }
                if hintMatch.hint.pgid > 1 { ownedPGIDs.insert(hintMatch.hint.pgid) }
            }
        }

        if !ownedPGIDs.isEmpty {
            for pgid in ownedPGIDs {
                for pid in index.pidsByPGID[pgid] ?? [] where pid > 0 {
                    owned.insert(pid)
                }
            }
        }

        let savedWithDir: [(process: SavedProjectProcess, dir: String)] = allSaved.compactMap { saved in
            guard let dir = PortHistoryItem.normalizeWorkingDirectory(saved.workingDirectory) else { return nil }
            return (saved, dir)
        }

        for port in allCombinedPorts where port.source == .hostProcess {
            let alreadyOwned = (port.pid > 0 && owned.contains(port.pid))
                || (port.rootPID.map { $0 > 0 && owned.contains($0) } == true)
                || (port.pgid > 1 && ownedPGIDs.contains(port.pgid))
            if alreadyOwned { continue }
            guard let portDir = PortHistoryItem.normalizeWorkingDirectory(
                port.rootWorkingDirectory ?? port.workingDirectory ?? port.workspaceID
            ) else { continue }
            if savedWithDir.contains(where: { entry in
                Self.workingDirectory(entry.dir, contains: portDir)
                    && Self.savedProcess(entry.process, matchesPort: port, rawByPID: rawProcessSnapshotByPID)
            }) {
                if port.pid > 0 { owned.insert(port.pid) }
                if let rootPID = port.rootPID, rootPID > 0 { owned.insert(rootPID) }
                if port.pgid > 1 { ownedPGIDs.insert(port.pgid) }
            }
        }

        if !ownedPGIDs.isEmpty {
            for pgid in ownedPGIDs {
                for pid in index.pidsByPGID[pgid] ?? [] where pid > 0 {
                    owned.insert(pid)
                }
            }
        }
        if !savedWithDir.isEmpty {
            for proc in allProcesses where !owned.contains(proc.pid) {
                guard let sysDir = PortHistoryItem.normalizeWorkingDirectory(proc.workingDirectory) else { continue }
                if savedWithDir.contains(where: { entry in
                    Self.workingDirectory(entry.dir, contains: sysDir)
                        && Self.savedProcess(entry.process, matchesSystemProcess: proc, rawByPID: rawProcessSnapshotByPID)
                }) {
                    owned.insert(proc.pid)
                }
            }
        }

        // Include any descendants of saved-project-owned parent processes (e.g. ./run-local.sh -> sh -> rest-api).
        var queue = owned.reduce(into: [Int32]()) { result, pid in
            if pid > 1 { result.append(pid) }
        }
        var head = 0
        while head < queue.count {
            let current = queue[head]
            head += 1
            for child in index.childrenByPPID[current] ?? [] where child > 1 {
                if owned.insert(child).inserted {
                    queue.append(child)
                }
            }
        }
        return owned
    }

    public func matchingLivePort(for process: SavedProjectProcess) -> ListeningPort? {
        matchingLivePort(for: process, supervisors: supervisedProcesses)
    }

    private func matchingLivePort(for process: SavedProjectProcess, supervisors: [SupervisedProcess]) -> ListeningPort? {
        let candidates = matchingLivePorts(for: process, supervisors: supervisors)
        guard !candidates.isEmpty else { return nil }
        if let exactBoth = candidates.first(where: {
            $0.port == process.port && ProcessTreeResolver.commandsAreEquivalent(
                $0.rootCommand,
                lhsWorkingDirectory: $0.rootWorkingDirectory ?? $0.workingDirectory ?? $0.workspaceID,
                process.command,
                rhsWorkingDirectory: process.workingDirectory
            )
        }) {
            return exactBoth
        }
        if let portMatch = candidates.first(where: { process.port != nil && $0.port == process.port }) {
            return portMatch
        }
        if let nonEphemeral = candidates.first(where: { !PortHistoryItem.isEphemeralPort($0.port) }) {
            return nonEphemeral
        }
        return candidates.first
    }

    public func matchingSupervisedProcess(for process: SavedProjectProcess) -> SupervisedProcess? {
        matchingSupervisedProcess(for: process, supervisors: supervisedProcesses)
    }

    private func matchingSupervisedProcess(for process: SavedProjectProcess, supervisors: [SupervisedProcess]) -> SupervisedProcess? {
        let candidates = supervisors.filter { Self.savedProcess(process, matchesSupervised: $0) }
        guard !candidates.isEmpty else { return nil }
        let active = candidates.filter { $0.state == .running || $0.state == .starting }
        let pool = active.isEmpty ? candidates : active
        let procCmd = PortHistoryItem.normalizeCommand(process.command)
        if let exactBoth = pool.first(where: {
            $0.port == process.port && ProcessTreeResolver.commandsAreEquivalent($0.command, process.command)
        }) {
            return exactBoth
        }
        if let cmdMatch = pool.first(where: {
            procCmd != nil && ProcessTreeResolver.commandsAreEquivalent($0.command, process.command)
        }) {
            return cmdMatch
        }
        return pool.first
    }

    public func displayState(forSavedProcess state: SavedProjectProcessRuntimeState) -> RuntimeDisplayState {
        let hostTransition = state.livePort.flatMap { hostPIDTransitions[$0.rootPID ?? $0.pid] ?? hostPIDTransitions[$0.pid] }
            ?? state.liveProcess.flatMap { hostPIDTransitions[$0.pid] }
        return RuntimeDisplayState.resolve(
            transition: savedProcessTransitions[state.process.id] ?? hostTransition,
            supervisedState: state.supervisedProcess?.state,
            isRunning: state.isRunning
        )
    }

    public func displayState(forSavedProject projection: SavedProjectProjection) -> RuntimeDisplayState {
        if let transition = savedProjectTransitions[projection.project.id] {
            return RuntimeDisplayState.resolve(transition: transition, isRunning: projection.runningCount > 0)
        }
        return projection.runningCount > 0 ? .running : .stopped
    }

    public func displayState(forHistoryRow row: HistoryRowProjection) -> RuntimeDisplayState {
        let hostTransition = row.livePort.flatMap { hostPIDTransitions[$0.rootPID ?? $0.pid] ?? hostPIDTransitions[$0.pid] }
        return RuntimeDisplayState.resolve(
            transition: historyTransitions[row.id] ?? hostTransition,
            supervisedState: row.supervisedProcess?.state,
            isRunning: row.isRunning
        )
    }

    public func displayState(forHostProcess proc: SystemProcess) -> RuntimeDisplayState {
        let supState = supervisedLifecycleSummaries.first(where: { $0.pid == proc.pid })?.state
        return RuntimeDisplayState.resolve(
            transition: hostPIDTransitions[proc.pid],
            supervisedState: supState,
            isRunning: true
        )
    }

    public func displayState(forComposeStack stack: ComposeStack) -> RuntimeDisplayState {
        if busyStackIDs.contains(stack.id) || stack.status == .transitioning {
            return .updating
        }
        switch stack.status {
        case .running, .partial:
            return .running
        case .stopped, .daemonOffline:
            return .stopped
        case .transitioning:
            return .updating
        }
    }

    public func startProject(id: UUID) async {
        guard let project = preferences.savedProjects.first(where: { $0.id == id }) else {
            return
        }
        busySavedProjectIDs.insert(id)
        savedProjectTransitions[id] = .starting

        var candidateProcesses: [SavedProjectProcess] = []
        for process in project.processes {
            let livePort = matchingLivePort(for: process)
            let liveProc = matchingLiveProcess(for: process)
            let supervised = matchingSupervisedProcess(for: process)
            let isAlreadyRunning = livePort != nil
                || liveProc != nil
                || supervised?.state == .running
                || supervised?.state == .starting
            let trimmedCmd = process.command.trimmingCharacters(in: .whitespacesAndNewlines)
            if !isAlreadyRunning && !trimmedCmd.isEmpty && !process.workingDirectory.isEmpty {
                candidateProcesses.append(process)
                busySavedProcessIDs.insert(process.id)
                savedProcessTransitions[process.id] = .starting
            }
        }

        defer {
            busySavedProjectIDs.remove(id)
            savedProjectTransitions.removeValue(forKey: id)
            for process in candidateProcesses {
                busySavedProcessIDs.remove(process.id)
                savedProcessTransitions.removeValue(forKey: process.id)
            }
        }

        await ensureLogServiceCallbackConfigured()
        await ensureSupervisorCallbackConfigured()

        var didRecordHints = false
        for process in candidateProcesses {
            let trimmedCmd = process.command.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                let launched = try await supervisor.launchSupervised(
                    command: trimmedCmd,
                    workingDirectory: process.workingDirectory,
                    port: process.port
                )
                if let pid = launched.pid, pid > 1 {
                    let inspected = portProbe.inspectProcess(pid: pid)
                    if let inspected { rawProcessSnapshotByPID[pid] = inspected }
                    if recordAttachmentHint(
                        for: process,
                        pid: pid,
                        rootPID: pid,
                        pgid: launched.pgid ?? inspected?.pgid ?? pid,
                        startTimeMicros: inspected?.startTimeMicros
                    ) {
                        didRecordHints = true
                    }
                }
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
        if didRecordHints {
            persistPreferencesSilently()
        }

        self.supervisedProcesses = await supervisor.allSupervisedProcesses()
        try? await Task.sleep(nanoseconds: 150_000_000)
        await refreshNow()
    }

    private struct RawTerminationTarget {
        let pid: Int32
        let rootPID: Int32?
        let pgid: Int32
        let port: UInt16?
    }

    private struct SavedProcessTerminationPlan {
        var supervisedIDs: [String] = []
        var externalPorts: [ListeningPort] = []
        var rawTargets: [RawTerminationTarget] = []
        var stoppingProcessIDs: [UUID] = []
        var stoppingHostPIDs: Set<Int32> = []
    }

    private func buildTerminationPlan(for processes: [SavedProjectProcess]) -> SavedProcessTerminationPlan {
        var plan = SavedProcessTerminationPlan()
        for process in processes {
            let activeSup = matchingSupervisedProcess(for: process).flatMap { sup in
                (sup.state == .running || sup.state == .starting) ? sup : nil
            }
            if let activeSup {
                plan.supervisedIDs.append(activeSup.id)
                if let pid = activeSup.pid, pid > 0 {
                    plan.stoppingHostPIDs.insert(pid)
                }
            }

            let livePorts = matchingLivePorts(for: process).filter { $0.source == .hostProcess }
            if !livePorts.isEmpty {
                for lp in livePorts {
                    plan.stoppingHostPIDs.insert(lp.pid)
                    if let rootPID = lp.rootPID, rootPID > 0 {
                        plan.stoppingHostPIDs.insert(rootPID)
                    }
                    if activeSup == nil || !port(lp, belongsToSupervised: activeSup!) {
                        plan.externalPorts.append(lp)
                    }
                }
            }

            let matchedLiveProc = (activeSup == nil && livePorts.isEmpty) ? matchingLiveProcess(for: process) : nil
            if let liveProc = matchedLiveProc {
                plan.stoppingHostPIDs.insert(liveProc.pid)
                plan.rawTargets.append(
                    RawTerminationTarget(
                        pid: liveProc.pid,
                        rootPID: liveProc.pid,
                        pgid: liveProc.pgid,
                        port: liveProc.listeningPorts.first ?? process.port
                    )
                )
            }

            let hintMatch = (activeSup == nil) ? validatedHintRawProcess(for: process) : nil
            if let hintMatch {
                let hintRoot = hintMatch.hint.rootPID ?? hintMatch.raw.pid
                let hintPGID = hintMatch.hint.pgid > 1 ? hintMatch.hint.pgid : hintMatch.raw.pgid
                plan.stoppingHostPIDs.insert(hintMatch.raw.pid)
                if hintRoot > 1 { plan.stoppingHostPIDs.insert(hintRoot) }
                plan.rawTargets.append(
                    RawTerminationTarget(
                        pid: hintMatch.raw.pid,
                        rootPID: hintRoot,
                        pgid: hintPGID,
                        port: process.port ?? livePorts.first?.port
                    )
                )
            }

            if activeSup != nil || !livePorts.isEmpty || matchedLiveProc != nil || hintMatch != nil {
                plan.stoppingProcessIDs.append(process.id)
            }
        }
        return plan
    }

    private func executeTerminationPlan(_ plan: SavedProcessTerminationPlan) async {
        if !plan.supervisedIDs.isEmpty {
            _ = await supervisor.terminateSupervised(ids: plan.supervisedIDs)
        }
        if !plan.externalPorts.isEmpty {
            await withTaskGroup(of: Void.self) { group in
                for port in plan.externalPorts {
                    group.addTask {
                        _ = await self.supervisor.terminate(port: port)
                    }
                }
            }
        }
        if !plan.rawTargets.isEmpty {
            await withTaskGroup(of: Void.self) { group in
                for target in plan.rawTargets {
                    group.addTask {
                        _ = await self.supervisor.terminateTargets(
                            pid: target.pid,
                            rootPID: target.rootPID,
                            pgid: target.pgid,
                            port: target.port
                        )
                    }
                }
            }
        }
    }

    public func stopProject(id: UUID) async {
        guard let project = preferences.savedProjects.first(where: { $0.id == id }) else {
            return
        }
        busySavedProjectIDs.insert(id)
        savedProjectTransitions[id] = .stopping

        let plan = buildTerminationPlan(for: project.processes)
        for procID in plan.stoppingProcessIDs {
            busySavedProcessIDs.insert(procID)
            savedProcessTransitions[procID] = .stopping
        }
        for pid in plan.stoppingHostPIDs {
            hostPIDTransitions[pid] = .stopping
        }

        defer {
            busySavedProjectIDs.remove(id)
            savedProjectTransitions.removeValue(forKey: id)
            for procID in plan.stoppingProcessIDs {
                busySavedProcessIDs.remove(procID)
                savedProcessTransitions.removeValue(forKey: procID)
            }
            for pid in plan.stoppingHostPIDs {
                hostPIDTransitions.removeValue(forKey: pid)
            }
        }

        await executeTerminationPlan(plan)
        if clearAttachmentHints(forProcessIDs: project.processes.map(\.id)) {
            persistPreferencesSilently()
        }

        self.supervisedProcesses = await supervisor.allSupervisedProcesses()
        await refreshNow()
    }

    public func startSavedProcess(_ process: SavedProjectProcess) async {
        busySavedProcessIDs.insert(process.id)
        savedProcessTransitions[process.id] = .starting
        defer {
            busySavedProcessIDs.remove(process.id)
            savedProcessTransitions.removeValue(forKey: process.id)
        }

        await ensureLogServiceCallbackConfigured()
        await ensureSupervisorCallbackConfigured()

        let livePort = matchingLivePort(for: process)
        let liveProc = matchingLiveProcess(for: process)
        let supervised = matchingSupervisedProcess(for: process)
        guard livePort == nil, liveProc == nil, supervised?.state != .running, supervised?.state != .starting else {
            return
        }

        do {
            let launched = try await supervisor.launchSupervised(
                command: process.command,
                workingDirectory: process.workingDirectory,
                port: process.port
            )
            recordLaunchHint(for: process, supervised: launched)
            self.supervisedProcesses = await supervisor.allSupervisedProcesses()
            try? await Task.sleep(nanoseconds: 150_000_000)
            await refreshNow()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func stopSavedProcess(_ process: SavedProjectProcess) async {
        let plan = buildTerminationPlan(for: [process])

        busySavedProcessIDs.insert(process.id)
        savedProcessTransitions[process.id] = .stopping
        for pid in plan.stoppingHostPIDs { hostPIDTransitions[pid] = .stopping }
        defer {
            busySavedProcessIDs.remove(process.id)
            savedProcessTransitions.removeValue(forKey: process.id)
            for pid in plan.stoppingHostPIDs { hostPIDTransitions.removeValue(forKey: pid) }
        }

        await executeTerminationPlan(plan)
        if clearAttachmentHints(forProcessIDs: [process.id]) {
            persistPreferencesSilently()
        }
        self.supervisedProcesses = await supervisor.allSupervisedProcesses()
        await refreshNow()
    }

    public func restartSavedProcess(_ process: SavedProjectProcess) async {
        let plan = buildTerminationPlan(for: [process])

        busySavedProcessIDs.insert(process.id)
        savedProcessTransitions[process.id] = .stopping
        for pid in plan.stoppingHostPIDs { hostPIDTransitions[pid] = .stopping }
        defer {
            busySavedProcessIDs.remove(process.id)
            savedProcessTransitions.removeValue(forKey: process.id)
            for pid in plan.stoppingHostPIDs { hostPIDTransitions.removeValue(forKey: pid) }
        }

        await ensureLogServiceCallbackConfigured()
        await ensureSupervisorCallbackConfigured()

        await executeTerminationPlan(plan)
        if clearAttachmentHints(forProcessIDs: [process.id]) {
            persistPreferencesSilently()
        }

        for pid in plan.stoppingHostPIDs { hostPIDTransitions.removeValue(forKey: pid) }
        savedProcessTransitions[process.id] = .starting

        do {
            let launched = try await supervisor.launchSupervised(
                command: process.command,
                workingDirectory: process.workingDirectory,
                port: process.port
            )
            recordLaunchHint(for: process, supervised: launched)
            self.supervisedProcesses = await supervisor.allSupervisedProcesses()
            try? await Task.sleep(nanoseconds: 150_000_000)
            await refreshNow()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func openConsole(forSavedProcess process: SavedProjectProcess) {
        consoleDetailTab = .logs
        if let project = preferences.savedProjects.first(where: { $0.processes.contains(where: { $0.id == process.id }) }) {
            let groupID = RuntimeGroupID.savedProject(id: project.id)
            if !isGroupExpanded(groupID, kind: .project) {
                setGroupExpanded(groupID, true)
            }
            consoleTab = .dev
            selectedConsoleItems = [.savedProcess(projectID: project.id, processID: process.id)]
            showConsoleWindow()
            return
        }
        if let livePort = matchingLivePort(for: process) {
            openConsole(for: livePort)
            consoleTab = .dev
        } else if let sup = matchingSupervisedProcess(for: process), let pid = sup.pid, pid > 0 {
            consoleTab = .dev
            openConsole(for: .hostProcess(pid: pid))
        } else if let liveProc = matchingLiveProcess(for: process), liveProc.pid > 0 {
            consoleTab = .dev
            openConsole(for: .hostProcess(pid: liveProc.pid))
        } else {
            consoleTab = .dev
            showConsoleWindow()
        }
    }

    public func runHistoryRow(_ row: HistoryRowProjection) async {
        guard !row.isRunning,
              let command = row.command?.trimmingCharacters(in: .whitespacesAndNewlines),
              !command.isEmpty,
              let cwd = row.workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
              !cwd.isEmpty else {
            return
        }
        busyHistoryIDs.insert(row.id)
        historyTransitions[row.id] = .starting
        defer {
            busyHistoryIDs.remove(row.id)
            historyTransitions.removeValue(forKey: row.id)
        }

        await ensureLogServiceCallbackConfigured()
        await ensureSupervisorCallbackConfigured()

        do {
            _ = try await supervisor.launchSupervised(
                command: command,
                workingDirectory: cwd,
                port: row.port
            )
            self.supervisedProcesses = await supervisor.allSupervisedProcesses()
            try? await Task.sleep(nanoseconds: 150_000_000)
            await refreshNow()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func stopHistoryRow(_ row: HistoryRowProjection) async {
        var trackedPIDs: Set<Int32> = []
        if let port = row.livePort {
            trackedPIDs.insert(port.pid)
            if let rootPID = port.rootPID, rootPID > 0 { trackedPIDs.insert(rootPID) }
        }
        if let supPID = row.supervisedProcess?.pid, supPID > 0 {
            trackedPIDs.insert(supPID)
        }
        busyHistoryIDs.insert(row.id)
        historyTransitions[row.id] = .stopping
        for pid in trackedPIDs { hostPIDTransitions[pid] = .stopping }
        defer {
            busyHistoryIDs.remove(row.id)
            historyTransitions.removeValue(forKey: row.id)
            for pid in trackedPIDs { hostPIDTransitions.removeValue(forKey: pid) }
        }

        if let port = row.livePort {
            _ = await supervisor.terminate(port: port)
        } else if let sup = row.supervisedProcess,
                  sup.state == .running || sup.state == .starting {
            _ = await supervisor.terminateSupervised(id: sup.id)
        }
        self.supervisedProcesses = await supervisor.allSupervisedProcesses()
        await refreshNow()
    }

    public func restartHistoryRow(_ row: HistoryRowProjection) async {
        var trackedPIDs: Set<Int32> = []
        if let port = row.livePort {
            trackedPIDs.insert(port.pid)
            if let rootPID = port.rootPID, rootPID > 0 { trackedPIDs.insert(rootPID) }
        }
        if let supPID = row.supervisedProcess?.pid, supPID > 0 {
            trackedPIDs.insert(supPID)
        }
        busyHistoryIDs.insert(row.id)
        historyTransitions[row.id] = .stopping
        for pid in trackedPIDs { hostPIDTransitions[pid] = .stopping }
        defer {
            busyHistoryIDs.remove(row.id)
            historyTransitions.removeValue(forKey: row.id)
            for pid in trackedPIDs { hostPIDTransitions.removeValue(forKey: pid) }
        }

        await ensureLogServiceCallbackConfigured()
        await ensureSupervisorCallbackConfigured()

        if let port = row.livePort {
            historyTransitions[row.id] = .starting
            for pid in trackedPIDs { hostPIDTransitions[pid] = .starting }
            let overrideCmd = effectiveRestartCommandOverride(for: port)
            do {
                _ = try await supervisor.restart(port: port, commandOverride: overrideCmd)
                self.supervisedProcesses = await supervisor.allSupervisedProcesses()
                try? await Task.sleep(nanoseconds: 250_000_000)
                await refreshNow()
            } catch {
                lastErrorMessage = error.localizedDescription
            }
            return
        }

        if let sup = row.supervisedProcess,
           sup.state == .running || sup.state == .starting {
            _ = await supervisor.terminateSupervised(id: sup.id)
        }
        for pid in trackedPIDs { hostPIDTransitions.removeValue(forKey: pid) }
        historyTransitions[row.id] = .starting
        if let command = row.command, !command.isEmpty,
           let cwd = row.workingDirectory, !cwd.isEmpty {
            do {
                _ = try await supervisor.launchSupervised(
                    command: command,
                    workingDirectory: cwd,
                    port: row.port
                )
                self.supervisedProcesses = await supervisor.allSupervisedProcesses()
                try? await Task.sleep(nanoseconds: 150_000_000)
                await refreshNow()
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
    }

    public func openConsole(forHistoryRow row: HistoryRowProjection) {
        consoleDetailTab = .logs
        if let port = row.livePort {
            openConsole(for: port)
        } else if let sup = row.supervisedProcess, let pid = sup.pid, pid > 0 {
            consoleTab = .dev
            openConsole(for: .hostProcess(pid: pid))
        } else {
            if let item = row.historyItem {
                consoleTab = historyItemTab(for: item)
            } else if row.isDocker {
                consoleTab = PortClassifier.isDatabaseContainer(
                    serviceName: row.processName,
                    imageName: nil,
                    publishedPorts: [row.port]
                ) ? .databases : .docker
            } else {
                consoleTab = PortClassifier.isHostDatabaseProcess(
                    name: row.processName,
                    executablePath: nil,
                    commandLine: row.command
                ) ? .databases : .dev
            }
            showConsoleWindow()
        }
    }

    // MARK: - Host Port Actions

    public func killPort(_ port: ListeningPort) async {
        busyPortIDs.insert(port.id)
        hostPIDTransitions[port.pid] = .stopping
        if let rootPID = port.rootPID, rootPID > 0 { hostPIDTransitions[rootPID] = .stopping }
        defer {
            busyPortIDs.remove(port.id)
            hostPIDTransitions.removeValue(forKey: port.pid)
            if let rootPID = port.rootPID, rootPID > 0 { hostPIDTransitions.removeValue(forKey: rootPID) }
        }
        _ = await supervisor.terminate(port: port)
        await refreshNow()
    }

    public func restartPort(_ port: ListeningPort) async {
        busyPortIDs.insert(port.id)
        hostPIDTransitions[port.pid] = .starting
        if let rootPID = port.rootPID, rootPID > 0 { hostPIDTransitions[rootPID] = .starting }
        defer {
            busyPortIDs.remove(port.id)
            hostPIDTransitions.removeValue(forKey: port.pid)
            if let rootPID = port.rootPID, rootPID > 0 { hostPIDTransitions.removeValue(forKey: rootPID) }
        }
        let overrideCmd = effectiveRestartCommandOverride(for: port)
        do {
            _ = try await supervisor.restart(port: port, commandOverride: overrideCmd)
            try? await Task.sleep(nanoseconds: 250_000_000)
            await refreshNow()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func supervisedLog(for port: ListeningPort) -> SupervisedProcess? {
        let activeFirst = supervisedProcesses.filter { $0.state == .running || $0.state == .starting }
        if let treeMatch = activeFirst.first(where: { self.port(port, belongsToSupervised: $0) }) {
            return treeMatch
        }
        let cwd = port.rootWorkingDirectory ?? port.workingDirectory ?? port.workspaceID
        let normCmd = PortHistoryItem.normalizeCommand(port.rootCommand)
        if let cwd {
            let norm = CanonicalPath.resolve(cwd)
            if let exact = supervisedProcesses.first(where: {
                $0.port == port.port && CanonicalPath.resolve($0.workspacePath) == norm
            }) {
                return exact
            }
            if normCmd != nil, let cmdMatch = supervisedProcesses.first(where: {
                CanonicalPath.resolve($0.workspacePath) == norm
                    && ProcessTreeResolver.commandsAreEquivalent($0.command, port.rootCommand)
            }) {
                return cmdMatch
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
        let showDocker = preferences.showDockerItems

        let projects: [RuntimeGroup] = base.projects.compactMap { group in
            var filtered = group
            if !showDocker {
                filtered.ports = filtered.ports.filter { !PortClassifier.isDockerPort($0) }
                filtered.composeStacks = []
            }
            if !trimmed.isEmpty {
                let headerMatches = group.title.lowercased().contains(trimmed)
                    || (group.folder?.folderPath.lowercased().contains(trimmed) ?? false)
                    || (group.folder?.displayPath.lowercased().contains(trimmed) ?? false)
                    || (group.folder?.repo?.name.lowercased().contains(trimmed) ?? false)
                    || (group.folder?.worktree?.branch.lowercased().contains(trimmed) ?? false)
                if !headerMatches {
                    filtered.ports = filtered.ports.filter { Self.port($0, matchesQuery: trimmed) }
                    filtered.composeStacks = filtered.composeStacks.filter {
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
            if !showDocker && group.kind == .compose {
                return nil
            }
            var filtered = group
            if !showDocker {
                filtered.ports = filtered.ports.filter { !PortClassifier.isDockerPort($0) }
            }
            if !trimmed.isEmpty {
                let headerMatches = group.title.lowercased().contains(trimmed)
                if !headerMatches {
                    filtered.ports = filtered.ports.filter { Self.port($0, matchesQuery: trimmed) }
                }
            }
            guard !filtered.ports.isEmpty else {
                return nil
            }
            return filtered
        }

        return (projects: projects, other: other)
    }

    public var popoverProjection: PopoverRuntimeProjection {
        let tab = selectedPopoverTab
        let historyEnabled = featureFlags.isProcessHistoryEnabled
        let runningOnly = historyEnabled && preferences.showRunningOnly
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let now = dateProvider()

        let allSavedProcesses = preferences.savedProjects.flatMap(\.processes)

        // 1. Saved Projects first (Dev tab only)
        let projectedProjects: [SavedProjectProjection]
        if tab == .dev {
            projectedProjects = preferences.savedProjects.compactMap { project in
                var processStates = project.processes.map { proc in
                    SavedProjectProcessRuntimeState(
                        process: proc,
                        livePort: matchingLivePort(for: proc),
                        liveProcess: matchingLiveProcess(for: proc),
                        supervisedProcess: matchingSupervisedProcess(for: proc)
                    )
                }
                if !trimmed.isEmpty {
                    let projectMatches = project.name.lowercased().contains(trimmed)
                    if !projectMatches {
                        processStates = processStates.filter { state in
                            Self.savedProcessState(state, matchesQuery: trimmed)
                        }
                        guard !processStates.isEmpty else {
                            return nil
                        }
                    }
                }
                return SavedProjectProjection(project: project, processes: processStates)
            }
        } else {
            projectedProjects = []
        }

        // 2. Active ports for the selected tab (+ stopped history rows when feature flag is enabled)
        let historyByID = historyEnabled
            ? Dictionary(uniqueKeysWithValues: preferences.portHistory.map { ($0.id, $0) })
            : [:]
        var matchedHistoryIDs = Set<String>()
        var historyRows: [HistoryRowProjection] = []

        let ownedPortIDs = savedProjectOwnedPortIDs()
        for port in allCombinedPorts {
            if ownedPortIDs.contains(port.id) {
                continue
            }
            guard PortClassifier.tab(for: port) == tab else {
                continue
            }
            let isDocker = PortClassifier.isDockerPort(port)

            let key = Self.historyKey(for: port)
            matchedHistoryIDs.insert(key)
            let historyEntry = historyByID[key]
            let workingDir = PortHistoryItem.normalizeWorkingDirectory(
                port.rootWorkingDirectory ?? port.workingDirectory ?? port.workspaceID
            )
            let command = PortHistoryItem.normalizeCommand(port.rootCommand)

            historyRows.append(
                HistoryRowProjection(
                    id: key,
                    port: port.port,
                    processName: port.processName,
                    command: command,
                    workingDirectory: workingDir,
                    isDocker: isDocker,
                    isRunning: true,
                    lastSeenAt: historyEntry?.lastSeenAt ?? now,
                    livePort: port,
                    supervisedProcess: supervisedLog(for: port),
                    historyItem: historyEntry
                )
            )
        }

        if historyEnabled {
            let activeSupervised = supervisedProcesses.filter { $0.state == .running || $0.state == .starting }
            for item in preferences.portHistory where !matchedHistoryIDs.contains(item.id) {
                if allSavedProcesses.contains(where: { Self.savedProcess($0, matchesHistoryItem: item) }) {
                    continue
                }
                let itemTab = historyItemTab(for: item)
                guard itemTab == tab else {
                    continue
                }

                let matchingSup = activeSupervised.first { proc in
                    matchesSupervisedProcess(proc, historyItem: item)
                }
                let isRunning = (matchingSup != nil)
                if runningOnly && !isRunning {
                    continue
                }

                historyRows.append(
                    HistoryRowProjection(
                        id: item.id,
                        port: item.port,
                        processName: item.processName,
                        command: item.command,
                        workingDirectory: item.workingDirectory,
                        isDocker: item.isDocker,
                        isRunning: isRunning,
                        lastSeenAt: item.lastSeenAt,
                        livePort: nil,
                        supervisedProcess: matchingSup,
                        historyItem: item
                    )
                )
            }
        }

        if !trimmed.isEmpty {
            historyRows = historyRows.filter { Self.historyRow($0, matchesQuery: trimmed) }
        }

        historyRows.sort { lhs, rhs in
            if lhs.isRunning != rhs.isRunning {
                return lhs.isRunning && !rhs.isRunning
            }
            if lhs.lastSeenAt != rhs.lastSeenAt {
                return lhs.lastSeenAt > rhs.lastSeenAt
            }
            if lhs.port != rhs.port {
                return lhs.port < rhs.port
            }
            return lhs.id < rhs.id
        }

        // 3. Compose stacks (Docker tab only)
        var visibleStacks: [ComposeStack] = []
        if tab == .docker {
            visibleStacks = mergedComposeStacks().filter { stack in
                if runningOnly {
                    let stackRunning = stack.status == .running || stack.status == .partial || stack.status == .transitioning
                    guard stackRunning else { return false }
                }
                if !trimmed.isEmpty {
                    let matchesStack = stack.projectName.lowercased().contains(trimmed)
                        || stack.workingDirectory.lowercased().contains(trimmed)
                        || stack.services.contains { svc in
                            svc.serviceName.lowercased().contains(trimmed)
                                || svc.publishedPorts.contains { String($0).contains(trimmed) || ":\($0)".contains(trimmed) }
                        }
                    guard matchesStack else { return false }
                }
                return true
            }
        }

        return PopoverRuntimeProjection(
            savedProjects: projectedProjects,
            historyItems: historyRows,
            composeStacks: visibleStacks
        )
    }

    private nonisolated static func savedProcessState(
        _ state: SavedProjectProcessRuntimeState,
        matchesQuery trimmed: String
    ) -> Bool {
        let proc = state.process
        if proc.name.lowercased().contains(trimmed)
            || proc.command.lowercased().contains(trimmed)
            || proc.workingDirectory.lowercased().contains(trimmed) {
            return true
        }
        if let expectedPort = proc.port,
           String(expectedPort).contains(trimmed) || ":\(expectedPort)".contains(trimmed) {
            return true
        }
        if let livePort = state.livePort, port(livePort, matchesQuery: trimmed) {
            return true
        }
        return false
    }

    private nonisolated static func historyRow(
        _ row: HistoryRowProjection,
        matchesQuery trimmed: String
    ) -> Bool {
        if String(row.port).contains(trimmed)
            || ":\(row.port)".contains(trimmed)
            || row.processName.lowercased().contains(trimmed)
            || (row.command?.lowercased().contains(trimmed) ?? false)
            || (row.workingDirectory?.lowercased().contains(trimmed) ?? false) {
            return true
        }
        if let livePort = row.livePort, port(livePort, matchesQuery: trimmed) {
            return true
        }
        return false
    }

    public var consoleSavedProjects: [SavedProjectProjection] {
        guard consoleTab == .dev else { return [] }
        let version = consoleSidebarVersion
        if let cached = cachedConsoleSavedProjects, cached.version == version {
            return cached.value
        }
        consoleSavedProjectsComputeCount += 1
        let trimmed = consoleSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let supervisors = supervisedLifecycleSummaries
        let result: [SavedProjectProjection] = preferences.savedProjects.compactMap { project in
            var processStates = project.processes.map { proc in
                SavedProjectProcessRuntimeState(
                    process: proc,
                    livePort: matchingLivePort(for: proc, supervisors: supervisors),
                    liveProcess: matchingLiveProcess(for: proc, supervisors: supervisors),
                    supervisedProcess: matchingSupervisedProcess(for: proc, supervisors: supervisors)
                )
            }
            if !trimmed.isEmpty {
                let projectMatches = project.name.lowercased().contains(trimmed)
                if !projectMatches {
                    processStates = processStates.filter { state in
                        Self.savedProcessState(state, matchesQuery: trimmed)
                    }
                    guard !processStates.isEmpty else {
                        return nil
                    }
                }
            }
            return SavedProjectProjection(project: project, processes: processStates)
        }
        cachedConsoleSavedProjects = (version, result)
        return result
    }

    public var ignoredProcessRules: [IgnoredProcessRule] {
        preferences.ignoredProcessRules
    }

    public func isIgnored(_ process: SystemProcess) -> Bool {
        preferences.ignoredProcessRules.contains { $0.matches(process) }
    }

    public func isIgnored(_ container: ConsoleSidebarContainerItem) -> Bool {
        preferences.ignoredProcessRules.contains { $0.matches(container) }
    }

    public func matchingIgnoredRule(for process: SystemProcess) -> IgnoredProcessRule? {
        preferences.ignoredProcessRules.first { $0.matches(process) }
    }

    public func matchingIgnoredRule(for container: ConsoleSidebarContainerItem) -> IgnoredProcessRule? {
        preferences.ignoredProcessRules.first { $0.matches(container) }
    }

    public func isIgnored(_ item: ConsoleSidebarItem) -> Bool {
        switch item {
        case .savedProcess:
            return false
        case let .hostProcess(pid):
            guard let proc = resolveHostProcess(pid: pid) else { return false }
            return isIgnored(proc)
        case let .container(_, projectName, serviceName):
            return preferences.ignoredProcessRules.contains {
                $0.matches(containerProjectName: projectName, serviceName: serviceName)
            }
        }
    }

    public func ignoreConsoleItems<S: Sequence>(_ items: S) where S.Element == ConsoleSidebarItem {
        var newRules: [IgnoredProcessRule] = []
        var existingIDs = Set(preferences.ignoredProcessRules.map(\.id))
        var ignoredSidebarItems = Set<ConsoleSidebarItem>()

        for item in items {
            switch item {
            case .savedProcess:
                continue
            case let .hostProcess(pid):
                guard let proc = resolveHostProcess(pid: pid) else { continue }
                let rule = IgnoredProcessRule.from(process: proc)
                if existingIDs.insert(rule.id).inserted {
                    newRules.append(rule)
                }
                ignoredSidebarItems.insert(item)
            case let .container(_, projectName, serviceName):
                let rule = IgnoredProcessRule.from(containerProjectName: projectName, serviceName: serviceName)
                if existingIDs.insert(rule.id).inserted {
                    newRules.append(rule)
                }
                ignoredSidebarItems.insert(item)
            }
        }

        if !newRules.isEmpty {
            preferences.ignoredProcessRules.append(contentsOf: newRules)
            persistPreferencesSilently()
        }

        if !showIgnoredConsoleItems && !ignoredSidebarItems.isEmpty {
            let remaining = selectedConsoleItems.subtracting(ignoredSidebarItems)
            if remaining != selectedConsoleItems {
                selectedConsoleItems = remaining
            }
        }
    }

    public func unignoreConsoleItems<S: Sequence>(_ items: S) where S.Element == ConsoleSidebarItem {
        var ruleIDsToRemove = Set<String>()
        for item in items {
            switch item {
            case .savedProcess:
                continue
            case let .hostProcess(pid):
                if let proc = resolveHostProcess(pid: pid),
                   let rule = matchingIgnoredRule(for: proc) {
                    ruleIDsToRemove.insert(rule.id)
                }
            case let .container(_, projectName, serviceName):
                for rule in preferences.ignoredProcessRules where rule.matches(containerProjectName: projectName, serviceName: serviceName) {
                    ruleIDsToRemove.insert(rule.id)
                }
            }
        }
        guard !ruleIDsToRemove.isEmpty else { return }
        preferences.ignoredProcessRules.removeAll { ruleIDsToRemove.contains($0.id) }
        persistPreferencesSilently()
    }

    public func unignoreRule(id: String) {
        let before = preferences.ignoredProcessRules.count
        preferences.ignoredProcessRules.removeAll { $0.id == id }
        guard preferences.ignoredProcessRules.count != before else { return }
        persistPreferencesSilently()
    }

    public func clearAllIgnoredRules() {
        guard !preferences.ignoredProcessRules.isEmpty else { return }
        preferences.ignoredProcessRules.removeAll()
        persistPreferencesSilently()
    }

    public var consoleRuntimeLayout: (projects: [RuntimeGroup], other: [RuntimeGroup]) {
        let version = consoleSidebarVersion
        if let cached = cachedConsoleLayout, cached.version == version {
            return cached.value
        }
        ConsoleTrace.event("LayoutBegin")
        defer { ConsoleTrace.event("LayoutEnd") }
        let ownedPIDs = savedProjectOwnedPIDs()
        let scoped = sortConsoleProcesses(scopedConsoleProcesses(ownedPIDs: ownedPIDs)).filter { !ownedPIDs.contains($0.pid) }
        let visibleProcesses = showIgnoredConsoleItems ? scoped : scoped.filter { !isIgnored($0) }
        let scopedContainers = scopedConsoleContainers()
        let visibleContainers: [ConsoleSidebarContainerItem] = showIgnoredConsoleItems
            ? scopedContainers
            : scopedContainers.filter { !isIgnored($0) }
        let result: (projects: [RuntimeGroup], other: [RuntimeGroup])
        if visibleProcesses.isEmpty && visibleContainers.isEmpty {
            result = ([], [])
        } else {
            let base = buildRuntimeLayout(
                processes: visibleProcesses,
                containers: visibleContainers,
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

            result = (
                projects: base.projects.compactMap(filterGroup),
                other: base.other.compactMap(filterGroup)
            )
        }
        cachedConsoleLayout = (version, result)
        return result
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
                if let rootPID = port.rootPID, rootPID > 0 {
                    projectIndexByPortPID[rootPID] = idx
                }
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
            // Only the menu bar resolves background ports through the full inventory.
            var processesByPID: [Int32: SystemProcess] = [:]
            for proc in allProcesses { processesByPID[proc.pid] = proc }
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
        if !isConsoleWindowOpen {
            consoleTab = .dev
        }
        showConsoleWindow()
    }

    private func showConsoleWindow() {
        ConsoleTrace.event("Open")
        onOpenConsoleWindow?()
    }

    public func selectConsoleTarget(_ target: ConsoleTarget?) {
        if let target {
            expandGroup(containing: target)
        }
        selectedConsoleTarget = target
    }

    public func selectConsoleGroup(_ group: RuntimeGroup, additive: Bool = false) {
        let groupItems = Set(group.consoleSidebarItems)
        guard !groupItems.isEmpty else { return }

        if additive {
            if groupItems.isSubset(of: selectedConsoleItems) {
                selectedConsoleItems.subtract(groupItems)
            } else {
                selectedConsoleItems.formUnion(groupItems)
            }
        } else {
            selectedConsoleItems = groupItems
        }
    }

    public func consoleGroupSelectionState(_ group: RuntimeGroup) -> ConsoleGroupSelectionState {
        let groupItems = Set(group.consoleSidebarItems)
        guard !groupItems.isEmpty else { return .none }
        let selectedCount = groupItems.intersection(selectedConsoleItems).count
        if selectedCount == 0 {
            return .none
        }
        if selectedCount == groupItems.count {
            return .all
        }
        return .partial
    }

    public func selectSavedProject(_ projection: SavedProjectProjection, additive: Bool = false) {
        let projectItems = Set(projection.consoleSidebarItems)
        guard !projectItems.isEmpty else { return }

        if additive {
            if projectItems.isSubset(of: selectedConsoleItems) {
                selectedConsoleItems.subtract(projectItems)
            } else {
                selectedConsoleItems.formUnion(projectItems)
            }
        } else {
            selectedConsoleItems = projectItems
        }
    }

    public func consoleSavedProjectSelectionState(_ projection: SavedProjectProjection) -> ConsoleGroupSelectionState {
        let projectItems = Set(projection.consoleSidebarItems)
        guard !projectItems.isEmpty else { return .none }
        let selectedCount = projectItems.intersection(selectedConsoleItems).count
        if selectedCount == 0 {
            return .none
        }
        if selectedCount == projectItems.count {
            return .all
        }
        return .partial
    }

    public func openConsole(for target: ConsoleTarget) {
        consoleDetailTab = .logs
        ConsoleTrace.event("OpenTarget")
        if let targetTab = inferredConsoleTab(for: target) {
            consoleTab = targetTab
        }
        expandGroup(containing: target)
        selectedConsoleTarget = target
        onOpenConsoleWindow?()
    }

    private func consoleTab(
        for process: SystemProcess,
        hostPortsByPID: [Int32: [ListeningPort]],
        ownedPIDs: Set<Int32>? = nil
    ) -> RuntimeTab {
        let resolvedOwnedPIDs = ownedPIDs ?? savedProjectOwnedPIDs()
        if resolvedOwnedPIDs.contains(process.pid) {
            return .dev
        }
        let match = WorkspaceRepoIndex.match(
            forWorkingDirectory: process.workingDirectory,
            in: repositories
        )
        return PortClassifier.tab(
            for: process,
            hostPortsByPID: hostPortsByPID,
            workspaceMatch: match
        )
    }

    private func hostPortsByPIDIndex() -> [Int32: [ListeningPort]] {
        var index: [Int32: [ListeningPort]] = [:]
        let trees = sidebarSupervisors.compactMap { sup -> (Int32, Set<Int32>)? in
            guard let pid = sup.pid, pid > 0 else { return nil }
            return (pid, supervisedTreePIDs(for: sup))
        }
        for port in hostPorts {
            if port.pid > 0 {
                index[port.pid, default: []].append(port)
            }
            if let rootPID = port.rootPID, rootPID > 0, rootPID != port.pid {
                index[rootPID, default: []].append(port)
            }
            for (pid, tree) in trees where port.source == .hostProcess && pid != port.pid && pid != port.rootPID {
                if tree.contains(port.pid) || port.rootPID.map(tree.contains) == true {
                    index[pid, default: []].append(port)
                }
            }
        }
        return index
    }

    private func historyItemTab(for item: PortHistoryItem) -> RuntimeTab {
        if item.isDocker {
            let matchedImage = allConsoleContainers.first(where: {
                $0.serviceName == item.processName || $0.publishedPorts.contains(item.port)
            })?.imageName
            return PortClassifier.isDatabaseContainer(
                serviceName: item.processName,
                imageName: matchedImage,
                publishedPorts: [item.port]
            ) ? .databases : .docker
        }
        return PortClassifier.isHostDatabaseProcess(
            name: item.processName,
            executablePath: nil,
            commandLine: item.command
        ) ? .databases : .dev
    }

    private func scopedConsoleContainers() -> [ConsoleSidebarContainerItem] {
        switch consoleTab {
        case .docker:
            return allConsoleContainers.filter {
                !PortClassifier.isDatabaseContainer(
                    serviceName: $0.serviceName,
                    imageName: $0.imageName,
                    publishedPorts: $0.publishedPorts
                )
            }
        case .databases:
            return allConsoleContainers.filter { container in
                let state = container.state.lowercased()
                guard state == "running" || state == "restarting" else { return false }
                return PortClassifier.isDatabaseContainer(
                    serviceName: container.serviceName,
                    imageName: container.imageName,
                    publishedPorts: container.publishedPorts
                )
            }
        case .dev, .other:
            return []
        }
    }

    private func inferredConsoleTab(for target: ConsoleTarget) -> RuntimeTab? {
        switch target {
        case let .container(containerID, projectName, serviceName):
            let matchedContainer = allConsoleContainers.first {
                $0.containerID == containerID || ($0.projectName == projectName && $0.serviceName == serviceName)
            }
            let effectiveService = matchedContainer?.serviceName ?? serviceName
            let matchingPort = composePorts.first {
                $0.id.contains(":\(containerID)") || ($0.composeProjectName == projectName && $0.composeServiceName == serviceName)
            }
            let effectiveImage = matchedContainer?.imageName ?? matchingPort?.containerImageName
            let effectivePorts = matchedContainer?.publishedPorts ?? matchingPort.map { [$0.port] } ?? []
            return PortClassifier.isDatabaseContainer(
                serviceName: effectiveService,
                imageName: effectiveImage,
                publishedPorts: effectivePorts
            ) ? .databases : .docker
        case let .hostProcess(pid):
            let ownedPIDs = savedProjectOwnedPIDs()
            if ownedPIDs.contains(pid) {
                return .dev
            }
            let hostPortsByPID = hostPortsByPIDIndex()
            if let proc = resolveHostProcess(pid: pid) {
                return consoleTab(for: proc, hostPortsByPID: hostPortsByPID, ownedPIDs: ownedPIDs)
            }
            if let port = hostPorts.first(where: { $0.pid == pid || $0.rootPID == pid }) {
                return PortClassifier.tab(for: port)
            }
            if supervisedProcesses.contains(where: { $0.pid == pid }) {
                return .dev
            }
            return nil
        }
    }

    private func expandGroup(containing target: ConsoleTarget) {
        let layout = runtimeLayout
        let allGroups = layout.projects + layout.other

        let containingGroup: RuntimeGroup?
        switch target {
        case let .hostProcess(pid):
            if let match = allGroups.first(where: { group in
                group.processes.contains(where: { $0.pid == pid })
                    || group.ports.contains(where: { $0.source == .hostProcess && ($0.pid == pid || $0.rootPID == pid) })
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
        consoleDetailTab = .logs
        if savedProjectOwnedPortIDs().contains(port.id) {
            consoleTab = .dev
        } else {
            consoleTab = PortClassifier.tab(for: port)
        }
        if port.source == .composeService {
            if let containerTarget = resolveContainerTarget(for: port) {
                openConsole(for: containerTarget)
                return
            }
        }
        if let supervised = supervisedLog(for: port), let pid = supervised.pid, pid > 0 {
            openConsole(for: .hostProcess(pid: pid))
        } else if let rootPID = port.rootPID, rootPID > 0,
                  allProcesses.isEmpty || allProcesses.contains(where: { $0.pid == rootPID }) {
            openConsole(for: .hostProcess(pid: rootPID))
        } else if port.pid > 0 {
            openConsole(for: .hostProcess(pid: port.pid))
        } else {
            showConsoleWindow()
        }
    }

    public func openConsole(for stack: ComposeStack, service: ComposeServiceInstance? = nil) {
        consoleDetailTab = .logs
        if let targetService = service ?? stack.services.first {
            consoleTab = PortClassifier.isDatabaseContainer(
                serviceName: targetService.serviceName,
                imageName: targetService.imageName,
                publishedPorts: targetService.publishedPorts
            ) ? .databases : .docker
            openConsole(
                for: .container(
                    containerID: targetService.containerID,
                    projectName: stack.projectName,
                    serviceName: targetService.serviceName
                )
            )
        } else {
            consoleTab = .docker
            showConsoleWindow()
        }
    }

    public func clearConsoleLogs() {
        logSession.entries = []
        expandedStructuredLogEntryIDs.removeAll()
        expandedStructuredViewModes.removeAll()
        clearLogEntrySelection()
        guard let request = logRequestID else { return }
        clearEpoch &+= 1
        Task { [processLogService, clearEpoch, logTargetTask] in
            if await processLogService.currentSnapshot().requestID != request {
                await logTargetTask?.value
            }
            await processLogService.clearLogs(request: request, epoch: clearEpoch)
        }
    }

    private func scopedConsoleProcesses(ownedPIDs: Set<Int32>? = nil) -> [SystemProcess] {
        let resolvedOwnedPIDs = ownedPIDs ?? savedProjectOwnedPIDs()
        let hostPortsByPID = hostPortsByPIDIndex()
        return allProcesses.filter { proc in
            guard !proc.listeningPorts.isEmpty || proc.isSupervised else {
                return false
            }
            return consoleTab(for: proc, hostPortsByPID: hostPortsByPID, ownedPIDs: resolvedOwnedPIDs) == consoleTab
        }
    }

    private func sortConsoleProcesses(_ processes: [SystemProcess]) -> [SystemProcess] {
        processes.sorted { lhs, rhs in
            switch consoleSortOrder {
            case .firstSeen:
                let lhsOrder = processFirstSeenOrder[lhs.pid] ?? UInt64.max
                let rhsOrder = processFirstSeenOrder[rhs.pid] ?? UInt64.max
                if lhsOrder != rhsOrder {
                    return lhsOrder < rhsOrder
                }
                return lhs.pid < rhs.pid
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
                        imageName: svc.imageName,
                        state: svc.state,
                        publishedPorts: svc.publishedPorts,
                        workingDirectory: stack.workingDirectory
                    )
                )
            }
        }
        items.append(contentsOf: standaloneContainers)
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
            || (item.imageName?.lowercased().contains(trimmed) ?? false)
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
        let visible = showIgnoredConsoleItems ? scoped : scoped.filter { !isIgnored($0) }
        let trimmed = consoleSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let queried = trimmed.isEmpty ? visible : visible.filter { Self.process($0, matchesQuery: trimmed) }
        return sortConsoleProcesses(queried)
    }

    public var filteredConsoleContainers: [ConsoleSidebarContainerItem] {
        let scoped = scopedConsoleContainers()
        guard !scoped.isEmpty else { return [] }
        let items = showIgnoredConsoleItems ? scoped : scoped.filter { !isIgnored($0) }
        let trimmed = consoleSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return items }
        return items.filter { Self.container($0, matchesQuery: trimmed) }
    }

    private func scheduleProjection() {
        defer { updateLogActions() }
        let query = logSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let params = RuntimeStoreSearchIndexCache.Projection(request: logSession.requestID,
            sources: logSession.activeSources, muted: mutedLogTargetIDs, filter: logSourceFilter,
            severity: minimumLogSeverity, processOnly: processLogsOnly, mode: logSearchMode)
        let request = LogProjectionRequest(projection: params, query: query,
            expanded: query.isEmpty ? [] : expandedStructuredLogEntryIDs,
            modes: query.isEmpty ? [:] : expandedStructuredViewModes)
        let needsFilter = !query.isEmpty || !params.muted.isEmpty || params.filter != .all ||
            params.severity != .debug || (params.processOnly && params.sources.contains(.unifiedLog))
        guard logSession.entryCount > 0, needsFilter else {
            projectionTask?.cancel()
            projectionTask = nil
            projectionRequest = nil
            if projected != nil { projected = nil }
            if isLogSearchPending { isLogSearchPending = false }
            return
        }
        if request != projectionRequest {
            projectionTask?.cancel()
            projectionTask = nil
            if projectionRequest?.projection.request != params.request { projected = nil }
            projectionRequest = request
            projectionWorker = LogProjectionWorker()
            isLogSearchPending = true
        }
        guard projectionTask == nil else { return }
        projectionTask = Task { [weak self, projectionWorker, snapshot = logSession] in
            var input = snapshot
            var needsCatchUp = true
            while !Task.isCancelled {
                guard let output = try? await projectionWorker.resolve(input, request: request),
                      !Task.isCancelled, let self, self.projectionRequest == request else { return }
                let behind = self.logSession.revision != output.revision
                if !needsCatchUp || !behind {
                    if let old = self.projected, old.request.query == request.query,
                       let active = old.index.activeLocation(at: self.activeSearchMatchIndex) {
                        self.activeSearchMatchIndex = output.index.rank(atOrAfter: active)
                    }
                    self.projected = output
                    self.isLogSearchPending = false
                    self.updateLogActions()
                }
                if !behind { self.projectionTask = nil; return }
                needsCatchUp = false
                input = self.logSession
            }
        }
    }

    public var filteredConsoleLogEntries: [LogEntry] {
        if let projected, projected.request == projectionRequest, projected.revision == logSession.revision {
            return projected.entries
        }
        let hasDirectProcessSources = logSession.activeSources.contains { $0 != .unifiedLog }
        let hasUnifiedSource = logSession.activeSources.contains(.unifiedLog)
        return filteredLogCache.resolve(
            entries: logSession.entries,
            logSearchQuery: logSearchQuery,
            logSearchMode: logSearchMode,
            logSourceFilter: logSourceFilter,
            minimumLogSeverity: minimumLogSeverity,
            mutedLogTargetIDs: mutedLogTargetIDs,
            processLogsOnly: processLogsOnly,
            hasDirectProcessSources: hasDirectProcessSources,
            hasUnifiedSource: hasUnifiedSource
        )
    }

    public var selectedLogTargets: [ProcessLogTargetDescriptor] {
        resolveLogSelection().targets
    }

    public func toggleMutedLogTarget(_ targetID: String) {
        if mutedLogTargetIDs.contains(targetID) {
            mutedLogTargetIDs.remove(targetID)
        } else {
            mutedLogTargetIDs.insert(targetID)
        }
        activeSearchMatchIndex = 0
    }

    public func isLogTargetMuted(_ targetID: String) -> Bool {
        mutedLogTargetIDs.contains(targetID)
    }

    public func toggleExpandedStructuredLogEntry(_ sequence: UInt64) {
        if expandedStructuredLogEntryIDs.contains(sequence) {
            expandedStructuredLogEntryIDs.remove(sequence)
            expandedStructuredViewModes.removeValue(forKey: sequence)
        } else {
            collapseAllStructuredLogEntries()
            expandedStructuredLogEntryIDs.insert(sequence)
            expandedStructuredViewModes[sequence] = .primary
        }
    }

    /// Accordion behaviour: only one structured (JSON/SQL) row is expanded at a time.
    private func collapseAllStructuredLogEntries() {
        guard !expandedStructuredLogEntryIDs.isEmpty else { return }
        expandedStructuredLogEntryIDs.removeAll()
        expandedStructuredViewModes.removeAll()
    }

    public func openOrToggleStructuredLogEntry(_ sequence: UInt64, mode: StructuredLogExpandedMode) {
        let currentMode = expandedStructuredViewModes[sequence] ?? .primary
        if expandedStructuredLogEntryIDs.contains(sequence) {
            if currentMode == mode {
                expandedStructuredLogEntryIDs.remove(sequence)
                expandedStructuredViewModes.removeValue(forKey: sequence)
            } else {
                expandedStructuredViewModes[sequence] = mode
            }
        } else {
            collapseAllStructuredLogEntries()
            expandedStructuredLogEntryIDs.insert(sequence)
            expandedStructuredViewModes[sequence] = mode
        }
    }

    public func toggleNestedJSONFormatting(for sequence: UInt64) {
        let currentMode = expandedStructuredViewModes[sequence] ?? .primary
        if !expandedStructuredLogEntryIDs.contains(sequence) {
            collapseAllStructuredLogEntries()
            expandedStructuredLogEntryIDs.insert(sequence)
            expandedStructuredViewModes[sequence] = .expandedNestedJSON
        } else if currentMode == .expandedNestedJSON {
            expandedStructuredViewModes[sequence] = .primary
        } else {
            expandedStructuredViewModes[sequence] = .expandedNestedJSON
        }
    }

    public func selectLogEntry(
        _ sequence: UInt64,
        isCommandPressed: Bool = false,
        isShiftPressed: Bool = false
    ) {
        if isShiftPressed, let anchor = lastSelectedLogEntryID {
            let visible = filteredConsoleLogEntries
            if let anchorIdx = visible.firstIndex(where: { $0.sequence == anchor }),
               let clickedIdx = visible.firstIndex(where: { $0.sequence == sequence }) {
                let lower = min(anchorIdx, clickedIdx)
                let upper = max(anchorIdx, clickedIdx)
                let rangeIDs = Set(visible[lower...upper].map(\.sequence))
                if isCommandPressed {
                    selectedLogEntryIDs.formUnion(rangeIDs)
                } else {
                    selectedLogEntryIDs = rangeIDs
                }
                return
            }
        }

        if isCommandPressed {
            if selectedLogEntryIDs.contains(sequence) {
                selectedLogEntryIDs.remove(sequence)
            } else {
                selectedLogEntryIDs.insert(sequence)
            }
            lastSelectedLogEntryID = sequence
        } else {
            selectedLogEntryIDs = [sequence]
            lastSelectedLogEntryID = sequence
        }
    }

    public func clearLogEntrySelection() {
        selectedLogEntryIDs.removeAll()
        lastSelectedLogEntryID = nil
    }

    public func parsedStructuredContent(for entry: LogEntry) -> ParsedStructuredLogContent? {
        structuredLogCache.parse(entry)
    }

    public func structuredBadgeInfo(for entry: LogEntry) -> StructuredLogBadgeInfo? {
        structuredLogCache.badgeInfo(for: entry)
    }

    public func expandedNestedJSONContent(for entry: LogEntry) -> (formatted: String, tokens: [StructuredToken])? {
        guard let parsed = parsedStructuredContent(for: entry), parsed.kind == .json else {
            return nil
        }
        return structuredLogCache.expandedNestedJSON(for: entry, rawJSON: parsed.rawPayload)
    }

    public func highlightedStructuredString(
        for entry: LogEntry,
        mode: StructuredLogExpandedMode,
        tokens: [StructuredToken],
        query: String,
        activeMatchIndex: Int?,
        colorForToken: (StructuredTokenKind) -> Color
    ) -> AttributedString {
        structuredLogCache.highlightedString(
            sequence: entry.sequence,
            mode: mode,
            tokens: tokens,
            query: query,
            activeMatchIndex: activeMatchIndex,
            colorForToken: colorForToken
        )
    }

    public func currentExpandedStructuredPayloads() -> [UInt64: String] {
        guard !expandedStructuredLogEntryIDs.isEmpty else { return [:] }
        var payloads: [UInt64: String] = [:]
        var entryBySeq: [UInt64: LogEntry] = [:]
        for entry in logSession.entries where expandedStructuredLogEntryIDs.contains(entry.sequence) {
            entryBySeq[entry.sequence] = entry
        }
        for seq in expandedStructuredLogEntryIDs {
            guard let entry = entryBySeq[seq],
                  let parsed = parsedStructuredContent(for: entry) else { continue }
            let mode = expandedStructuredViewModes[seq] ?? .primary
            switch mode {
            case .primary:
                payloads[seq] = parsed.formattedPayload
            case .embeddedSQL:
                if let sqlField = parsed.embeddedSQLFields.first {
                    payloads[seq] = sqlField.formattedPayload
                } else {
                    payloads[seq] = parsed.formattedPayload
                }
            case .expandedNestedJSON:
                if let nested = expandedNestedJSONContent(for: entry) {
                    payloads[seq] = nested.formatted
                } else {
                    payloads[seq] = parsed.formattedPayload
                }
            }
        }
        return payloads
    }

    var logSearchBuildCount: Int { searchIndexCache.buildCount }

    public func currentLogSearchIndex() -> LogSearchIndex {
        if let projected, projected.request == projectionRequest, projected.revision == logSession.revision {
            return projected.index
        }
        let trimmed = logSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return LogSearchIndex() }
        let visible = filteredConsoleLogEntries
        return searchIndexCache.resolve(
            projection: .init(request: logSession.requestID, sources: logSession.activeSources,
                              muted: mutedLogTargetIDs, filter: logSourceFilter,
                              severity: minimumLogSeverity, processOnly: processLogsOnly, mode: logSearchMode),
            entries: visible,
            query: logSearchQuery,
            expandedIDs: expandedStructuredLogEntryIDs,
            expandedModes: expandedStructuredViewModes,
            payloadProvider: { self.currentExpandedStructuredPayloads() }
        )
    }

    public func stepSearchMatch(
        delta: Int,
        expandedStructuredPayloads: [UInt64: String] = [:]
    ) -> LogSearchMatchLocation? {
        return navigate(delta: delta, index: expandedStructuredPayloads.isEmpty ? currentLogSearchIndex() :
            LogSearchHighlighter.buildMatchIndex(entries: filteredConsoleLogEntries, query: logSearchQuery,
                                                 expandedStructuredPayloads: expandedStructuredPayloads))
    }

    public func stepDisplayedMatch(delta: Int) {
        guard !isLogSearchPending else { return }
        _ = navigate(delta: delta, index: displayedLogIndex)
    }

    private func navigate(delta: Int, index: LogSearchIndex) -> LogSearchMatchLocation? {
        guard index.totalCount > 0 else {
            activeSearchMatchIndex = 0
            searchScrollTargetSequence = nil
            return nil
        }
        activeSearchMatchIndex = index.wrappedIndex(from: activeSearchMatchIndex, delta: delta)
        let loc = index.activeLocation(at: activeSearchMatchIndex)
        searchScrollTargetSequence = loc?.entrySequence
        searchScrollRequestToken &+= 1
        return loc
    }

    public var selectedSavedProcessState: (project: SavedProject, state: SavedProjectProcessRuntimeState)? {
        guard selectedConsoleItems.count == 1,
              case let .savedProcess(projectID, processID) = selectedConsoleItems.first,
              let project = preferences.savedProjects.first(where: { $0.id == projectID }),
              let proc = project.processes.first(where: { $0.id == processID }) else {
            return nil
        }
        let state = SavedProjectProcessRuntimeState(
            process: proc,
            livePort: matchingLivePort(for: proc),
            liveProcess: matchingLiveProcess(for: proc),
            supervisedProcess: matchingSupervisedProcess(for: proc)
        )
        return (project: project, state: state)
    }

    public func resolveHostProcess(pid: Int32) -> SystemProcess? {
        if let found = processTopologyIndex.processByPID[pid] {
            return found
        }
        if let portMatch = hostPorts.first(where: { $0.pid == pid || $0.rootPID == pid }) {
            let effectivePID = (portMatch.rootPID == pid) ? pid : portMatch.pid
            return SystemProcess(
                pid: effectivePID,
                ppid: portMatch.ppid,
                pgid: portMatch.pgid,
                uid: portMatch.uid,
                name: portMatch.processName,
                executablePath: portMatch.executablePath,
                commandLine: portMatch.rootCommand,
                workingDirectory: portMatch.rootWorkingDirectory ?? portMatch.workingDirectory,
                cpuPercent: portMatch.cpuPercent,
                memoryBytes: portMatch.memoryBytes,
                listeningPorts: [portMatch.port],
                isSupervised: supervisedLifecycleSummaries.contains { $0.pid == pid && ($0.state == .running || $0.state == .starting) }
            )
        }
        if let raw = rawProcessSnapshotByPID[pid] {
            return systemProcess(from: raw)
        }
        return nil
    }

    public var selectedConsoleProcess: SystemProcess? {
        guard case let .hostProcess(pid) = selectedConsoleTarget else { return nil }
        return resolveHostProcess(pid: pid)
    }

    private func resolveConsoleTarget(for item: ConsoleSidebarItem) -> ConsoleTarget? {
        switch item {
        case let .hostProcess(pid):
            return .hostProcess(pid: pid)
        case let .container(containerID, projectName, serviceName):
            return .container(containerID: containerID, projectName: projectName, serviceName: serviceName)
        case let .savedProcess(projectID, processID):
            guard let project = preferences.savedProjects.first(where: { $0.id == projectID }),
                  let proc = project.processes.first(where: { $0.id == processID }) else {
                return nil
            }
            if let livePort = matchingLivePort(for: proc), livePort.source == .composeService {
                return resolveContainerTarget(for: livePort)
            }
            if let sup = matchingSupervisedProcess(for: proc),
               sup.state == .running || sup.state == .starting,
               let pid = sup.pid,
               pid > 0 {
                return .hostProcess(pid: pid)
            }
            if let livePort = matchingLivePort(for: proc) {
                if let sup = supervisedLog(for: livePort), let pid = sup.pid, pid > 0 {
                    return .hostProcess(pid: pid)
                }
                if let rootPID = livePort.rootPID, rootPID > 0,
                   allProcesses.isEmpty || allProcesses.contains(where: { $0.pid == rootPID }) {
                    return .hostProcess(pid: rootPID)
                }
                if livePort.pid > 0 {
                    return .hostProcess(pid: livePort.pid)
                }
            }
            if let liveProc = matchingLiveProcess(for: proc), liveProc.pid > 0 {
                return .hostProcess(pid: liveProc.pid)
            }
            return nil
        }
    }

    private func syncSelectedConsoleTargetFromItems() {
        let resolved: ConsoleTarget?
        if selectedConsoleItems.count == 1, let single = selectedConsoleItems.first {
            resolved = resolveConsoleTarget(for: single)
        } else {
            resolved = nil
        }
        let targetChanged = resolved != selectedConsoleTarget
        isSyncingConsoleSelection = true
        selectedConsoleTarget = resolved
        isSyncingConsoleSelection = false
        syncLogTargetsIfNeeded(resetUIState: targetChanged || selectedConsoleItems.count != 1)
    }

    private func syncSavedProcessTargetsIfNeeded() {
        guard !selectedConsoleItems.isEmpty else { return }
        if selectedConsoleItems.count == 1,
           let single = selectedConsoleItems.first,
           case .savedProcess = single {
            let resolved = resolveConsoleTarget(for: single)
            if resolved != selectedConsoleTarget {
                isSyncingConsoleSelection = true
                selectedConsoleTarget = resolved
                isSyncingConsoleSelection = false
            }
        }
        syncLogTargetsIfNeeded(resetUIState: false)
    }

    struct ReplayStamp: Equatable {
        let id: String
        let start: Date
        let total: UInt64
        let count: Int

        init(_ process: SupervisedProcess) {
            id = process.id
            start = process.startedAt
            total = process.logBuffer.totalAppendedCount
            count = process.logBuffer.count
        }
    }

    private func resolveLogSelection() -> (
        targets: [ProcessLogTargetDescriptor],
        replay: [(descriptor: ProcessLogTargetDescriptor, process: SupervisedProcess)]
    ) {
        let sortedItems = selectedConsoleItems.sorted { $0.id < $1.id }
        var targets: [ProcessLogTargetDescriptor] = []
        var replay: [(ProcessLogTargetDescriptor, SupervisedProcess)] = []
        var seenTargetIDs = Set<String>()

        for item in sortedItems {
            let colorIndex = targets.count
            switch item {
            case let .hostProcess(pid):
                let target = ConsoleTarget.hostProcess(pid: pid)
                guard seenTargetIDs.insert(target.id).inserted else { continue }
                let process = resolveHostProcess(pid: pid)
                let label = process?.name ?? "PID \(pid)"
                targets.append(
                    ProcessLogTargetDescriptor(
                        target: target,
                        targetID: target.id,
                        serviceLabel: label,
                        colorIndex: colorIndex,
                        stdoutOnly: [process?.name, process?.executablePath, process?.commandLine]
                            .contains(where: ProcessTreeResolver.usesNodeStdout)
                    )
                )

            case let .container(containerID, projectName, serviceName):
                let target = ConsoleTarget.container(
                    containerID: containerID,
                    projectName: projectName,
                    serviceName: serviceName
                )
                guard seenTargetIDs.insert(target.id).inserted else { continue }
                targets.append(
                    ProcessLogTargetDescriptor(
                        target: target,
                        targetID: target.id,
                        serviceLabel: serviceName,
                        colorIndex: colorIndex
                    )
                )

            case let .savedProcess(projectID, processID):
                guard let project = preferences.savedProjects.first(where: { $0.id == projectID }),
                      let proc = project.processes.first(where: { $0.id == processID }) else {
                    continue
                }
                if let resolvedTarget = resolveConsoleTarget(for: item) {
                    guard seenTargetIDs.insert(resolvedTarget.id).inserted else { continue }
                    targets.append(
                        ProcessLogTargetDescriptor(
                            target: resolvedTarget,
                            targetID: resolvedTarget.id,
                            serviceLabel: proc.name,
                            colorIndex: colorIndex,
                            stdoutOnly: ProcessTreeResolver.usesNodeStdout(proc.command)
                        )
                    )
                } else if let sup = matchingSupervisedProcess(for: proc), sup.logBuffer.count > 0 {
                    guard seenTargetIDs.insert(item.id).inserted else { continue }
                    targets.append(
                        ProcessLogTargetDescriptor(
                            target: nil,
                            targetID: item.id,
                            serviceLabel: proc.name,
                            colorIndex: colorIndex,
                            stdoutOnly: ProcessTreeResolver.usesNodeStdout(proc.command)
                        )
                    )
                    replay.append((targets[colorIndex], sup))
                }
            }
        }
        return (targets, replay)
    }

    private func pruneStaleConsoleSelection(includeAllProcesses: Bool) {
        guard includeAllProcesses, !selectedConsoleItems.isEmpty else { return }
        let activeSupervisedPIDs = Set(
            supervisedProcesses
                .filter { $0.state == .running || $0.state == .starting }
                .compactMap(\.pid)
        )
        let livePIDs = Set(allProcesses.map(\.pid))
            .union(hostPorts.map(\.pid))
            .union(hostPorts.compactMap(\.rootPID))
            .union(activeSupervisedPIDs)
        let liveContainerIDs = Set(allConsoleContainers.map(\.containerID))

        let filtered = selectedConsoleItems.filter { item in
            switch item {
            case let .savedProcess(projectID, processID):
                return preferences.savedProjects.contains { proj in
                    proj.id == projectID && proj.processes.contains { $0.id == processID }
                }
            case let .hostProcess(pid):
                return livePIDs.contains(pid)
            case let .container(containerID, _, _):
                return liveContainerIDs.contains(containerID)
            }
        }
        if filtered != selectedConsoleItems {
            selectedConsoleItems = filtered
        }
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

    public var resolvedCommandForSelectedProcess: String? {
        guard let proc = selectedConsoleProcess else { return nil }
        if let matchingPort = hostPorts.first(where: { $0.pid == proc.pid || $0.rootPID == proc.pid }) {
            let overrideCmd = effectiveRestartCommandOverride(for: matchingPort)
            return overrideCmd ?? matchingPort.rootCommand ?? proc.commandLine ?? proc.executablePath
        }
        return proc.commandLine ?? proc.executablePath
    }

    public var relaunchCandidateForSelectedProcess: RelaunchCandidate? {
        guard let proc = selectedConsoleProcess, !proc.isSupervised else { return nil }
        let currentUID = currentUIDProvider()
        guard currentUID == 0 || proc.uid == currentUID else { return nil }

        if let matchingPort = hostPorts.first(where: { $0.pid == proc.pid || $0.rootPID == proc.pid }) {
            let overrideCmd = effectiveRestartCommandOverride(for: matchingPort)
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

        if let rawInfo = rawProcessSnapshotByPID[proc.pid] {
            let root = ProcessTreeResolver.resolveRoot(for: rawInfo) { pid in
                rawProcessSnapshotByPID[pid]
            }
            let command = (root.command ?? proc.commandLine ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let cwd = (root.workingDirectory ?? proc.workingDirectory ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !command.isEmpty && !cwd.isEmpty {
                return RelaunchCandidate(
                    command: command,
                    workingDirectory: cwd,
                    port: proc.listeningPorts.first,
                    matchingPort: nil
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
        hostPIDTransitions[proc.pid] = .starting
        defer { hostPIDTransitions.removeValue(forKey: proc.pid) }
        let wasSavedSelection: Bool = {
            if selectedConsoleItems.count == 1,
               let first = selectedConsoleItems.first,
               case .savedProcess = first {
                return true
            }
            return false
        }()
        await ensureLogServiceCallbackConfigured()
        await ensureSupervisorCallbackConfigured()
        do {
            let launched: SupervisedProcess
            if let port = candidate.matchingPort {
                launched = try await supervisor.restart(port: port, commandOverride: candidate.command)
            } else {
                let rawInfo = portProbe.inspectProcess(pid: proc.pid)
                let root = rawInfo.map { info in
                    ProcessTreeResolver.resolveRoot(for: info) { pid in
                        portProbe.inspectProcess(pid: pid)
                    }
                }
                _ = await supervisor.terminateTargets(
                    pid: proc.pid,
                    rootPID: root?.rootPID ?? proc.pid,
                    pgid: (root?.rootPGID ?? 0) > 0 ? (root?.rootPGID ?? proc.pgid) : proc.pgid,
                    port: candidate.port
                )
                launched = try await supervisor.launchSupervised(
                    command: candidate.command,
                    workingDirectory: candidate.workingDirectory,
                    port: candidate.port
                )
            }
            self.supervisedProcesses = await supervisor.allSupervisedProcesses()
            if wasSavedSelection {
                syncSavedProcessTargetsIfNeeded()
            } else if let newPID = launched.pid, newPID > 0 {
                selectConsoleTarget(.hostProcess(pid: newPID))
            }
            await refreshNow()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func terminateSelectedProcess() async {
        guard let proc = selectedConsoleProcess else { return }
        hostPIDTransitions[proc.pid] = .stopping
        defer { hostPIDTransitions.removeValue(forKey: proc.pid) }
        await terminateHostProcessModel(proc)
        self.supervisedProcesses = await supervisor.allSupervisedProcesses()
        await refreshNow()
    }

    public func terminateHostProcesses<S: Sequence>(_ pids: S) async where S.Element == Int32 {
        let uniquePIDs = Set(pids)
        for pid in uniquePIDs {
            hostPIDTransitions[pid] = .stopping
        }
        defer {
            for pid in uniquePIDs {
                hostPIDTransitions.removeValue(forKey: pid)
            }
        }
        for pid in uniquePIDs {
            guard let proc = resolveHostProcess(pid: pid) else { continue }
            await terminateHostProcessModel(proc)
        }
        self.supervisedProcesses = await supervisor.allSupervisedProcesses()
        await refreshNow()
    }

    private func terminateHostProcessModel(_ proc: SystemProcess) async {
        let activeSup = supervisedProcesses.first(where: { sup in
            guard sup.state == .running || sup.state == .starting else { return false }
            if sup.pid == proc.pid { return true }
            if let supPGID = sup.pgid, supPGID > 1, supPGID == proc.pgid { return true }
            return false
        })
        let matchingPorts = hostPorts.filter { portItem in
            portItem.pid == proc.pid
                || portItem.rootPID == proc.pid
                || (activeSup.map { self.port(portItem, belongsToSupervised: $0) } ?? false)
        }

        if let activeSup {
            _ = await supervisor.terminateSupervised(id: activeSup.id)
        }
        if !matchingPorts.isEmpty {
            for matchingPort in matchingPorts {
                if activeSup == nil || !port(matchingPort, belongsToSupervised: activeSup!) {
                    _ = await supervisor.terminate(port: matchingPort)
                }
            }
            return
        }
        if activeSup == nil {
            _ = await supervisor.terminateTargets(
                pid: proc.pid,
                rootPID: proc.pid,
                pgid: proc.pgid,
                port: proc.listeningPorts.first
            )
        }
    }

    public func startSavedProcesses(_ refs: [(projectID: UUID, processID: UUID)]) async {
        await ensureLogServiceCallbackConfigured()
        await ensureSupervisorCallbackConfigured()

        var candidateProcesses: [SavedProjectProcess] = []
        for ref in refs {
            guard let project = preferences.savedProjects.first(where: { $0.id == ref.projectID }),
                  let proc = project.processes.first(where: { $0.id == ref.processID }) else {
                continue
            }
            let livePort = matchingLivePort(for: proc)
            let liveProc = matchingLiveProcess(for: proc)
            let supervised = matchingSupervisedProcess(for: proc)
            let isRunning = livePort != nil
                || liveProc != nil
                || supervised?.state == .running
                || supervised?.state == .starting
            let trimmedCmd = proc.command.trimmingCharacters(in: .whitespacesAndNewlines)
            if !isRunning && !trimmedCmd.isEmpty && !proc.workingDirectory.isEmpty {
                candidateProcesses.append(proc)
                busySavedProcessIDs.insert(proc.id)
                savedProcessTransitions[proc.id] = .starting
            }
        }
        defer {
            for proc in candidateProcesses {
                busySavedProcessIDs.remove(proc.id)
                savedProcessTransitions.removeValue(forKey: proc.id)
            }
        }

        var didRecordHints = false
        for proc in candidateProcesses {
            let trimmedCmd = proc.command.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                let launched = try await supervisor.launchSupervised(
                    command: trimmedCmd,
                    workingDirectory: proc.workingDirectory,
                    port: proc.port
                )
                if let pid = launched.pid, pid > 1 {
                    let inspected = portProbe.inspectProcess(pid: pid)
                    if let inspected { rawProcessSnapshotByPID[pid] = inspected }
                    if recordAttachmentHint(
                        for: proc,
                        pid: pid,
                        rootPID: pid,
                        pgid: launched.pgid ?? inspected?.pgid ?? pid,
                        startTimeMicros: inspected?.startTimeMicros
                    ) {
                        didRecordHints = true
                    }
                }
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
        if didRecordHints {
            persistPreferencesSilently()
        }
        self.supervisedProcesses = await supervisor.allSupervisedProcesses()
        try? await Task.sleep(nanoseconds: 150_000_000)
        await refreshNow()
    }

    public func stopSavedProcesses(_ refs: [(projectID: UUID, processID: UUID)]) async {
        var processes: [SavedProjectProcess] = []
        for ref in refs {
            guard let project = preferences.savedProjects.first(where: { $0.id == ref.projectID }),
                  let proc = project.processes.first(where: { $0.id == ref.processID }) else {
                continue
            }
            processes.append(proc)
        }
        let plan = buildTerminationPlan(for: processes)
        for procID in plan.stoppingProcessIDs {
            busySavedProcessIDs.insert(procID)
            savedProcessTransitions[procID] = .stopping
        }
        for pid in plan.stoppingHostPIDs {
            hostPIDTransitions[pid] = .stopping
        }
        defer {
            for procID in plan.stoppingProcessIDs {
                busySavedProcessIDs.remove(procID)
                savedProcessTransitions.removeValue(forKey: procID)
            }
            for pid in plan.stoppingHostPIDs {
                hostPIDTransitions.removeValue(forKey: pid)
            }
        }

        await executeTerminationPlan(plan)
        if clearAttachmentHints(forProcessIDs: processes.map(\.id)) {
            persistPreferencesSilently()
        }
        self.supervisedProcesses = await supervisor.allSupervisedProcesses()
        await refreshNow()
    }

    // MARK: - Log Notes

    public func sendLogEntriesToNotes(entrySequenceOverride: UInt64? = nil) {
        guard consoleDetailTab == .logs else { return }
        let selected = entrySequenceOverride.map { Set([$0]) } ?? selectedLogEntryIDs
        guard !selected.isEmpty else { return }

        let sessionID = logMetadata.sessionID
        let epoch = logMetadata.clearEpoch
        var capturedSequences = Set(logNotes.compactMap { note in
            note.sourceSessionID == sessionID && note.sourceClearEpoch == epoch ? note.sourceSequence : nil
        })
        let entries = displayedLogEntries.filter { selected.contains($0.sequence) }.sorted {
            ($0.timestamp, $0.sequence) < ($1.timestamp, $1.sequence)
        }
        let capturedAt = dateProvider()
        let targets = logMetadata.targets
        let notes = entries.compactMap { entry -> LogNoteEntry? in
            guard capturedSequences.insert(entry.sequence).inserted else { return nil }
            let target = targets.first { $0.targetID == entry.targetID }
            let cwd = workingDirectoryForTargetID(entry.targetID ?? target?.targetID)
            return LogNoteEntry(
                entry: entry,
                capturedAt: capturedAt,
                serviceLabel: entry.serviceLabel ?? target?.serviceLabel,
                serviceColorIndex: entry.serviceColorIndex ?? target?.colorIndex,
                workingDirectory: cwd,
                sourceSessionID: sessionID,
                sourceClearEpoch: epoch
            )
        }
        guard !notes.isEmpty else { return }
        logNotes.append(contentsOf: notes)
        prepareStructuredLogNotes(notes)
        persistLogNotesImmediately()
    }

    public func sendLogEntryWithContextToNotes(entrySequence: UInt64, radius: Int = 5) {
        guard let anchorIdx = displayedLogEntries.firstIndex(where: { $0.sequence == entrySequence }) else {
            return
        }
        let safeRadius = max(0, radius)
        let startIdx = max(0, anchorIdx - safeRadius)
        let endIdx = min(displayedLogEntries.count - 1, anchorIdx + safeRadius)
        let targets = logMetadata.targets

        let contextLines = displayedLogEntries[startIdx...endIdx].map { entry in
            let target = targets.first { $0.targetID == entry.targetID }
            return LogNoteContextLine(
                entry: entry,
                isPrimary: entry.sequence == entrySequence,
                serviceLabel: entry.serviceLabel ?? target?.serviceLabel
            )
        }

        let sessionID = logMetadata.sessionID
        let epoch = logMetadata.clearEpoch
        if let existingIdx = logNotes.firstIndex(where: {
            $0.sourceSessionID == sessionID && $0.sourceClearEpoch == epoch && $0.sourceSequence == entrySequence
        }) {
            if logNotes[existingIdx].contextLines.isEmpty || logNotes[existingIdx].contextLines.count < contextLines.count {
                logNotes[existingIdx].contextLines = contextLines
                persistLogNotesImmediately()
            }
            return
        }

        let anchorEntry = displayedLogEntries[anchorIdx]
        let target = targets.first { $0.targetID == anchorEntry.targetID }
        let note = LogNoteEntry(
            entry: anchorEntry,
            capturedAt: dateProvider(),
            serviceLabel: anchorEntry.serviceLabel ?? target?.serviceLabel,
            serviceColorIndex: anchorEntry.serviceColorIndex ?? target?.colorIndex,
            contextLines: contextLines,
            workingDirectory: workingDirectoryForTargetID(anchorEntry.targetID ?? target?.targetID),
            sourceSessionID: sessionID,
            sourceClearEpoch: epoch
        )
        logNotes.append(note)
        prepareStructuredLogNotes([note])
        persistLogNotesImmediately()
    }

    @discardableResult
    public func createScratchpadNote(
        title: String? = nil,
        message: String = "",
        annotation: String = "",
        tags: [String] = []
    ) -> LogNoteEntry {
        let now = dateProvider()
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = LogNoteEntry(
            capturedAt: now,
            entryTimestamp: now,
            source: .supervised,
            severity: .default,
            message: message,
            annotation: annotation,
            origin: .scratchpad,
            title: trimmedTitle?.isEmpty == true ? nil : trimmedTitle,
            tags: tags,
            workingDirectory: defaultNoteWorkingDirectory()
        )
        logNotes.append(note)
        prepareStructuredLogNotes([note])
        persistLogNotesImmediately()
        return note
    }

    @discardableResult
    public func pasteClipboardAsNote(clipboardString: String? = nil) -> LogNoteEntry? {
        let raw = clipboardString ?? NSPasteboard.general.string(forType: .string)
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return createScratchpadNote(message: raw)
    }

    public func updateScratchpadNote(id: UUID, title: String? = nil, message: String? = nil) {
        guard let index = logNotes.firstIndex(where: { $0.id == id }) else { return }
        var changed = false
        if let title {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = trimmed.isEmpty ? nil : trimmed
            if logNotes[index].title != normalized {
                logNotes[index].title = normalized
                changed = true
            }
        }
        var messageChanged = false
        if let message, logNotes[index].origin == .scratchpad, logNotes[index].message != message {
            logNotes[index].message = message
            changed = true
            messageChanged = true
        }
        guard changed else { return }
        if messageChanged {
            prepareStructuredLogNotes([logNotes[index]])
            if compareNoteIDs.contains(id) && compareNoteIDs.count == 2 {
                recomputeNoteDiffIfNeeded()
            }
        }
        scheduleDebouncedLogNotesSave()
    }

    public func updateLogNoteAnnotation(id: UUID, annotation: String) {
        guard let index = logNotes.firstIndex(where: { $0.id == id }),
              logNotes[index].annotation != annotation else { return }
        logNotes[index].annotation = annotation
        scheduleDebouncedLogNotesSave()
    }

    public func toggleLogNoteNestedJSONExpansion(id: UUID) {
        guard let index = logNotes.firstIndex(where: { $0.id == id }) else { return }
        logNotes[index].expandNestedJSON.toggle()
        persistLogNotesImmediately()
        if compareNoteIDs.contains(id) && compareNoteIDs.count == 2 {
            recomputeNoteDiffIfNeeded()
        }
    }

    public func addLogNoteTag(id: UUID, tag: String) {
        guard let normalized = LogNoteEntry.normalizedTag(tag),
              let index = logNotes.firstIndex(where: { $0.id == id }) else { return }
        let updated = LogNoteEntry.normalizedTags(logNotes[index].tags + [normalized])
        guard updated != logNotes[index].tags else { return }
        logNotes[index].tags = updated
        persistLogNotesImmediately()
    }

    public func removeLogNoteTag(id: UUID, tag: String) {
        guard let index = logNotes.firstIndex(where: { $0.id == id }) else { return }
        let before = logNotes[index].tags
        logNotes[index].tags.removeAll { $0.caseInsensitiveCompare(tag) == .orderedSame }
        guard logNotes[index].tags != before else { return }
        persistLogNotesImmediately()
    }

    public func toggleLogNoteCollapsed(id: UUID) {
        guard let index = logNotes.firstIndex(where: { $0.id == id }) else { return }
        logNotes[index].isCollapsed.toggle()
        persistLogNotesImmediately()
    }

    public var areAllLogNotesCollapsed: Bool {
        !logNotes.isEmpty && logNotes.allSatisfy(\.isCollapsed)
    }

    public func setAllLogNotesCollapsed(_ collapsed: Bool) {
        guard !logNotes.isEmpty else { return }
        var changed = false
        for index in logNotes.indices where logNotes[index].isCollapsed != collapsed {
            logNotes[index].isCollapsed = collapsed
            changed = true
        }
        if changed {
            persistLogNotesImmediately()
        }
    }

    public func deleteLogNote(id: UUID) {
        logNotes.removeAll { $0.id == id }
        logNoteAnalysisCache.values.removeValue(forKey: id)
        if timingBaselineNoteID == id {
            timingBaselineNoteID = nil
        }
        pruneComparisonForDeletedNotes(Set([id]))
        persistLogNotesImmediately()
    }

    public func clearLogNotes() {
        logNotes.removeAll()
        logNoteAnalysisCache.values.removeAll()
        timingBaselineNoteID = nil
        clearNoteComparison()
        persistLogNotesImmediately()
    }

    public var hasActiveNotesFilters: Bool {
        !notesSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || notesServiceFilter != nil
            || notesPayloadFilter != .all
            || notesSeverityFilter != nil
            || notesTagFilter != nil
    }

    public func resetNotesFilters() {
        notesSearchQuery = ""
        notesServiceFilter = nil
        notesPayloadFilter = .all
        notesSeverityFilter = nil
        notesTagFilter = nil
    }

    public var availableNoteServices: [String] {
        Array(Set(logNotes.compactMap { note -> String? in
            guard let label = note.serviceLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !label.isEmpty else { return nil }
            return label
        })).sorted()
    }

    public var availableNoteTags: [String] {
        LogNoteEntry.normalizedTags(logNotes.flatMap(\.tags)).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    public var filteredLogNotes: [LogNoteEntry] {
        let query = notesSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return logNotes.filter { note in
            if let expectedService = notesServiceFilter, note.serviceLabel != expectedService {
                return false
            }
            if let expectedSeverity = notesSeverityFilter, note.severity != expectedSeverity {
                return false
            }
            if let expectedTag = notesTagFilter,
               !note.tags.contains(where: { $0.caseInsensitiveCompare(expectedTag) == .orderedSame }) {
                return false
            }

            let analysis = logNoteAnalysisCache.values[note.id]
            let content = analysis?.structured ?? LogNoteStructuredContent.parse(note.message)

            switch notesPayloadFilter {
            case .all:
                break
            case .scratchpad:
                if note.origin != .scratchpad { return false }
            case .json:
                if content?.parsed.kind != .json { return false }
            case .sql:
                if content?.parsed.kind != .sql { return false }
            case .plain:
                if content != nil { return false }
            }

            guard !query.isEmpty else { return true }

            let metadata: [String?] = [
                note.title, note.message, note.serviceLabel, note.source.displayName,
                note.source.shortBadgeLabel, note.subsystem, note.category, note.annotation,
                note.severity.displayName, note.formattedTimestamp,
                content?.parsed.formattedPayload, content?.nestedJSON?.formatted,
                analysis?.runnableSQL
            ]
            if metadata.contains(where: { $0?.localizedCaseInsensitiveContains(query) == true }) {
                return true
            }
            if note.tags.contains(where: { $0.localizedCaseInsensitiveContains(query) }) {
                return true
            }
            if content?.parsed.embeddedSQLFields.contains(where: {
                $0.formattedPayload.localizedCaseInsensitiveContains(query)
            }) == true {
                return true
            }
            if note.contextLines.contains(where: {
                $0.message.localizedCaseInsensitiveContains(query)
            }) {
                return true
            }
            return false
        }
    }

    // MARK: - Notes Comparison

    public func toggleCompareNote(id: UUID) {
        if let existingIdx = compareNoteIDs.firstIndex(of: id) {
            compareNoteIDs.remove(at: existingIdx)
        } else if compareNoteIDs.count < 2 {
            compareNoteIDs.append(id)
        } else {
            compareNoteIDs[1] = id
        }
        if compareNoteIDs.count == 2 {
            recomputeNoteDiffIfNeeded()
        } else {
            noteDiffTask?.cancel()
            activeNoteDiff = nil
            isComputingNoteDiff = false
        }
    }

    public func swapComparedNotes() {
        guard compareNoteIDs.count == 2 else { return }
        compareNoteIDs.swapAt(0, 1)
        recomputeNoteDiffIfNeeded()
    }

    public func clearNoteComparison() {
        compareNoteIDs.removeAll()
        noteDiffTask?.cancel()
        noteDiffTask = nil
        activeNoteDiff = nil
        isComputingNoteDiff = false
    }

    private func pruneComparisonForDeletedNotes(_ deletedIDs: Set<UUID>) {
        guard !compareNoteIDs.isEmpty else { return }
        let before = compareNoteIDs
        compareNoteIDs.removeAll { deletedIDs.contains($0) }
        if compareNoteIDs != before {
            if compareNoteIDs.count == 2 {
                recomputeNoteDiffIfNeeded()
            } else {
                noteDiffTask?.cancel()
                activeNoteDiff = nil
                isComputingNoteDiff = false
            }
        }
    }

    public func recomputeNoteDiffIfNeeded() {
        noteDiffTask?.cancel()
        guard compareNoteIDs.count == 2,
              let left = logNotes.first(where: { $0.id == compareNoteIDs[0] }),
              let right = logNotes.first(where: { $0.id == compareNoteIDs[1] }) else {
            clearNoteComparison()
            return
        }
        let leftID = left.id
        let rightID = right.id
        let leftContent = logNoteAnalysisCache.values[leftID]?.structured
        let rightContent = logNoteAnalysisCache.values[rightID]?.structured
        isComputingNoteDiff = true

        noteDiffTask = Task { [weak self] in
            let diffResult = await Task.detached(priority: .userInitiated) {
                LogNoteDiffEngine.diff(
                    left: left,
                    right: right,
                    leftContent: leftContent,
                    rightContent: rightContent
                )
            }.value
            guard !Task.isCancelled, let self else { return }
            guard self.compareNoteIDs == [leftID, rightID] else { return }
            self.activeNoteDiff = diffResult
            self.isComputingNoteDiff = false
        }
    }

    public func copyNoteDiffToClipboard(clipboardWriter: ((String) -> Void)? = nil) {
        guard let diff = activeNoteDiff else { return }
        let leftNote = logNotes.first { $0.id == diff.leftNoteID }
        let rightNote = logNotes.first { $0.id == diff.rightNoteID }
        let leftLabel = leftNote.map { noteDisplayLabel($0) } ?? "Left"
        let rightLabel = rightNote.map { noteDisplayLabel($0) } ?? "Right"
        let changesOnly = noteDiffChangesOnly
        let summary = diff.formattedSummary(leftLabel: leftLabel, rightLabel: rightLabel, changesOnly: changesOnly)
        if let clipboardWriter {
            clipboardWriter(summary)
        } else {
            copyPrepared { summary }
        }
    }

    private func noteDisplayLabel(_ note: LogNoteEntry) -> String {
        let title = note.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty { return "\(title) (\(note.formattedTimestamp))" }
        if let svc = note.serviceLabel, !svc.isEmpty { return "\(svc) (\(note.formattedTimestamp))" }
        return "\(note.source.displayName) (\(note.formattedTimestamp))"
    }

    // MARK: - Notes Timing & Jump to Log

    public func toggleTimingBaseline(id: UUID) {
        guard logNotes.contains(where: { $0.id == id }) else { return }
        timingBaselineNoteID = (timingBaselineNoteID == id) ? nil : id
    }

    public func noteTimings(for notes: [LogNoteEntry]) -> [UUID: LogNoteTimingInfo] {
        LogNoteTimingFormatter.computeTimings(
            for: notes,
            baselineNoteID: timingBaselineNoteID,
            allNotes: logNotes
        )
    }

    public func canJumpToLiveLog(_ note: LogNoteEntry) -> Bool {
        guard note.origin == .logEntry,
              let seq = note.sourceSequence,
              let sessionID = note.sourceSessionID,
              logMetadata.sessionID == sessionID,
              logMetadata.clearEpoch == note.sourceClearEpoch else {
            return false
        }
        return displayedLogEntries.contains { $0.sequence == seq }
    }

    public func jumpToLiveLog(for note: LogNoteEntry) {
        guard canJumpToLiveLog(note), let seq = note.sourceSequence else { return }
        consoleDetailTab = .logs
        isLogTailPaused = true
        selectedLogEntryIDs = [seq]
        lastSelectedLogEntryID = seq
        searchScrollTargetSequence = seq
        searchScrollRequestToken &+= 1
    }

    // MARK: - Notes Copy, Export & IDE Opening

    public nonisolated func formattedLogNoteLine(_ note: LogNoteEntry) -> String {
        let service = note.serviceLabel.map { " [\($0)]" } ?? ""
        return "[\(note.formattedTimestamp)]\(service) [\(note.source.shortBadgeLabel)] [\(note.severity.displayName)] \(note.message)"
    }

    public func copyLogNoteFullLine(_ note: LogNoteEntry) {
        copyPrepared { self.formattedLogNoteLine(note) }
    }

    public func copyAllLogNotes() {
        let notes = filteredLogNotes
        guard !notes.isEmpty else { return }
        copyPrepared { notes.map { self.formattedLogNoteLine($0) }.joined(separator: "\n") }
    }

    public func copyLogNoteFormatted(_ note: LogNoteEntry) {
        copyLogNotePayload(note, raw: false)
    }

    public func copyLogNoteRaw(_ note: LogNoteEntry) {
        copyLogNotePayload(note, raw: true)
    }

    public func copyLogNoteSQL(_ note: LogNoteEntry, fieldIndex: Int, raw: Bool = false) {
        copyLogNotePayload(note, raw: raw, fieldIndex: fieldIndex)
    }

    public func copyNoteRunnableSQL(_ note: LogNoteEntry, fieldIndex: Int? = nil) {
        let cached = logNoteAnalysisCache.values[note.id]
        copyPrepared {
            let analysis = cached ?? LogNotePreparedAnalysis.analyze(note: note)
            if let fieldIndex {
                return analysis.embeddedRunnableSQL[fieldIndex]
            }
            return analysis.runnableSQL
        }
    }

    public func buildAINotesExportContext(noteID: UUID? = nil) -> AINotesExportContext {
        let exportedNotes: [LogNoteEntry]
        if let noteID {
            exportedNotes = logNotes.filter { $0.id == noteID }
        } else {
            exportedNotes = filteredLogNotes
        }

        var structuredMap: [UUID: LogNoteStructuredContent] = [:]
        var runnableMap: [UUID: String] = [:]
        var embeddedRunnableMap: [UUID: [Int: String]] = [:]

        for note in exportedNotes {
            if let analysis = logNoteAnalysisCache.values[note.id] {
                if let s = analysis.structured { structuredMap[note.id] = s }
                if let r = analysis.runnableSQL { runnableMap[note.id] = r }
                if !analysis.embeddedRunnableSQL.isEmpty { embeddedRunnableMap[note.id] = analysis.embeddedRunnableSQL }
            }
        }

        return AINotesExportContext(
            notes: exportedNotes,
            structuredByNoteID: structuredMap,
            runnableSQLByNoteID: runnableMap,
            embeddedRunnableSQLByNoteID: embeddedRunnableMap,
            filters: AINotesFilterSummary(
                searchQuery: notesSearchQuery,
                serviceFilter: notesServiceFilter,
                payloadFilter: notesPayloadFilter,
                severityFilter: notesSeverityFilter,
                tagFilter: notesTagFilter
            ),
            fallbackWorkingDirectory: defaultNoteWorkingDirectory(),
            exportedAt: dateProvider()
        )
    }

    public func copyNotesAsMarkdown(
        noteID: UUID? = nil,
        clipboardWriter: ((String) -> Void)? = nil
    ) {
        let context = buildAINotesExportContext(noteID: noteID)
        guard !context.notes.isEmpty else { return }
        if let clipboardWriter {
            let markdown = AILogExportService.formatNotesMarkdownBundle(context)
            clipboardWriter(markdown)
        } else {
            copyPrepared {
                AILogExportService.formatNotesMarkdownBundle(context)
            }
        }
    }

    public func exportNotesToAI(
        agent: InstalledAIAgentCLI? = nil,
        noteID: UUID? = nil,
        clipboardWriter: ((String) -> Void)? = nil
    ) {
        let context = buildAINotesExportContext(noteID: noteID)
        guard !context.notes.isEmpty else { return }
        let terminal = preferences.preferredTerminalBundleID
        let tools = installedTools
        clipboardGeneration &+= 1
        let token = clipboardGeneration
        let previous = NSPasteboard.general.changeCount

        if let clipboardWriter {
            let markdown = AILogExportService.formatNotesMarkdownBundle(context)
            if let agent {
                let result = AILogExportService.launchNotes(
                    agent: agent,
                    context: context,
                    preferredTerminalBundleID: terminal,
                    toolLauncher: toolLauncher,
                    installedTools: tools,
                    preparedMarkdown: markdown,
                    clipboardWriter: clipboardWriter
                )
                switch result {
                case let .launched(cli, terminalName, _):
                    aiExportStatusMessage = "Launched \(cli.displayName) in \(terminalName)."
                case let .copiedFallback(reason, _):
                    aiExportStatusMessage = reason
                }
            } else {
                clipboardWriter(markdown)
                aiExportStatusMessage = "Copied AI notes bundle to clipboard."
            }
            return
        }

        Task {
            let markdown = await Task.detached(priority: .userInitiated) {
                AILogExportService.formatNotesMarkdownBundle(context)
            }.value
            let writer: (String) -> Void = { text in
                guard self.clipboardGeneration == token, NSPasteboard.general.changeCount == previous else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            if let agent {
                let result = AILogExportService.launchNotes(
                    agent: agent,
                    context: context,
                    preferredTerminalBundleID: terminal,
                    toolLauncher: toolLauncher,
                    installedTools: tools,
                    preparedMarkdown: markdown,
                    clipboardWriter: writer
                )
                switch result {
                case let .launched(cli, terminalName, _):
                    aiExportStatusMessage = "Launched \(cli.displayName) in \(terminalName)."
                case let .copiedFallback(reason, _):
                    aiExportStatusMessage = reason
                }
            } else if clipboardGeneration == token, NSPasteboard.general.changeCount == previous {
                writer(markdown)
                aiExportStatusMessage = "Copied AI notes bundle to clipboard."
            }
        }
    }

    public func openSourceLocationInIDE(_ location: SourceFileLocationInsight) {
        let preferredIDE = ExternalToolService.selectPreferredTool(
            kind: .ide,
            preferredBundleID: preferences.preferredIDEBundleID,
            installed: installedTools
        )
        try? toolLauncher.openFile(
            filePath: location.resolvedPath,
            line: location.line,
            column: location.column,
            with: preferredIDE
        )
    }

    private func copyLogNotePayload(_ note: LogNoteEntry, raw: Bool, fieldIndex: Int? = nil) {
        let cached = logNoteAnalysisCache.values[note.id]?.structured
        copyPrepared {
            let content = cached ?? LogNoteStructuredContent.parse(note.message)
            return Self.formattedLogNotePayload(note, content: content, raw: raw, fieldIndex: fieldIndex)
        }
    }

    nonisolated static func formattedLogNotePayload(
        _ note: LogNoteEntry,
        content: LogNoteStructuredContent?,
        raw: Bool,
        fieldIndex: Int? = nil
    ) -> String? {
        if let fieldIndex {
            guard let fields = content?.parsed.embeddedSQLFields, fields.indices.contains(fieldIndex) else {
                return nil
            }
            return raw ? fields[fieldIndex].rawPayload : fields[fieldIndex].formattedPayload
        }
        guard let content else { return note.message }
        if raw { return content.parsed.rawPayload }
        return (note.expandNestedJSON ? content.nestedJSON?.formatted : nil) ?? content.parsed.formattedPayload
    }

    public func structuredLogNote(_ id: UUID) -> LogNoteStructuredContent? {
        logNoteAnalysisCache.values[id]?.structured
    }

    public func noteAnalysis(_ id: UUID) -> LogNotePreparedAnalysis? {
        logNoteAnalysisCache.values[id]
    }

    private func prepareStructuredLogNotes(_ notes: [LogNoteEntry]) {
        let now = dateProvider()
        Task { [weak self] in
            let prepared = await Task.detached(priority: .userInitiated) {
                LogNoteAnalysisCache.prepare(notes, referenceDate: now)
            }.value
            guard let self else { return }
            let retained = Dictionary(uniqueKeysWithValues: self.logNotes.map { ($0.id, $0) })
            for (noteID, analysis) in prepared {
                guard let current = retained[noteID], current.message == analysis.message else { continue }
                self.logNoteAnalysisCache.values[noteID] = analysis
            }
            self.logNoteAnalysisCache.values = self.logNoteAnalysisCache.values.filter { retained[$0.key] != nil }
        }
    }

    // MARK: - Notes Persistence Scheduling

    private func scheduleDebouncedLogNotesSave() {
        hasPendingLogNotesPersistence = true
        logNotesDebounceTask?.cancel()
        logNotesDebounceTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.persistLogNotesImmediately()
        }
    }

    private func persistLogNotesImmediately() {
        logNotesDebounceTask?.cancel()
        logNotesDebounceTask = nil
        hasPendingLogNotesPersistence = false
        let snapshot = logNotes
        let store = notesStore
        let priorTask = logNotesWriteTask
        logNotesWriteTask = Task.detached(priority: .utility) {
            await priorTask?.value
            try? store.save(snapshot)
        }
    }

    public func flushLogNotesPersistence() async {
        logNotesDebounceTask?.cancel()
        logNotesDebounceTask = nil
        hasPendingLogNotesPersistence = false
        let priorTask = logNotesWriteTask
        await priorTask?.value
        let snapshot = logNotes
        let store = notesStore
        await Task.detached(priority: .utility) {
            try? store.save(snapshot)
        }.value
    }

    private func defaultNoteWorkingDirectory() -> String? {
        if let targetID = logMetadata.targets.first?.targetID,
           let cwd = workingDirectoryForTargetID(targetID) {
            return cwd
        }
        return selectedLogTargets.first.flatMap { workingDirectoryForTargetID($0.targetID) }
    }

    private func workingDirectoryForTargetID(_ targetID: String?) -> String? {
        guard let targetID else { return nil }
        if targetID.hasPrefix("pid:"), let pid = Int32(targetID.dropFirst(4)) {
            let proc = resolveHostProcess(pid: pid)
            let matchingPort = hostPorts.first { $0.pid == pid || $0.rootPID == pid }
            return matchingPort?.rootWorkingDirectory ?? matchingPort?.workingDirectory ?? proc?.workingDirectory
        }
        if targetID.hasPrefix("container:") {
            let containerID = String(targetID.dropFirst("container:".count))
            if let container = allConsoleContainers.first(where: { $0.containerID == containerID }) {
                return container.workingDirectory
            }
        }
        for project in preferences.savedProjects {
            if let proc = project.processes.first(where: {
                ConsoleSidebarItem.savedProcess(projectID: project.id, processID: $0.id).id == targetID
            }) {
                return proc.workingDirectory
            }
        }
        return nil
    }

    public func formattedSingleLogLine(_ entry: LogEntry) -> String {
        formatLogEntriesForClipboard([entry], includeMetadata: true)
    }

    public func formattedSelectedLogsForClipboard() -> String {
        let selected = filteredConsoleLogEntries.filter { selectedLogEntryIDs.contains($0.sequence) }
        return formatLogEntriesForClipboard(selected, includeMetadata: true)
    }

    public func formattedVisibleLogsForClipboard() -> String {
        formatLogEntriesForClipboard(filteredConsoleLogEntries, includeMetadata: true)
    }

    public func formattedLastLinesForClipboard(count: Int = 100) -> String {
        let slice = Array(filteredConsoleLogEntries.suffix(max(0, count)))
        return formatLogEntriesForClipboard(slice, includeMetadata: true)
    }

    public func formattedErrorLogsForClipboard() -> String {
        let errors = filteredConsoleLogEntries.filter { $0.severity >= .error }
        return formatLogEntriesForClipboard(errors, includeMetadata: true)
    }

    public func formattedRawMessagesForClipboard(useSelectionIfPresent: Bool = false) -> String {
        let targetEntries: [LogEntry]
        if useSelectionIfPresent && !selectedLogEntryIDs.isEmpty {
            targetEntries = filteredConsoleLogEntries.filter { selectedLogEntryIDs.contains($0.sequence) }
        } else {
            targetEntries = filteredConsoleLogEntries
        }
        return formatLogEntriesForClipboard(targetEntries, includeMetadata: false)
    }

    private func formatLogEntriesForClipboard(_ entries: [LogEntry], includeMetadata: Bool) -> String {
        LogCopy(rows: entries, selected: [], includeService: selectedLogTargets.count > 1)
            .format(includeMetadata ? .visible : .raw)
    }

    public func freezeDisplayedLogs() -> LogCopy {
        LogCopy(rows: displayedLogEntries, selected: selectedLogEntryIDs, includeService: logSession.targets.count > 1)
    }

    @ObservationIgnored private var clipboardGeneration: UInt64 = 0

    #if CONSOLE_BENCHMARK
    public private(set) var benchmarkCopy: String?
    #endif

    public func copyDisplayedLogs(_ preset: LogCopyPreset) {
        let frozen = freezeDisplayedLogs()
        #if CONSOLE_BENCHMARK
        benchmarkCopy = frozen.format(preset)
        return
        #else
        copyPrepared { frozen.format(preset) }
        #endif
    }

    public func copyPrepared(_ prepare: @escaping @Sendable () async -> String?) {
        clipboardGeneration &+= 1
        let token = clipboardGeneration
        let previous = NSPasteboard.general.changeCount
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { await prepare() }.value
            guard let self, token == self.clipboardGeneration, let result,
                  previous == NSPasteboard.general.changeCount else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(result, forType: .string)
        }
    }

    public func exportDisplayedLogs(agent: InstalledAIAgentCLI? = nil, entrySequenceOverride: UInt64? = nil) {
        let context = buildAILogExportContext(entrySequenceOverride: entrySequenceOverride, displayed: true)
        let terminal = preferences.preferredTerminalBundleID
        let tools = installedTools
        clipboardGeneration &+= 1
        let token = clipboardGeneration
        let previous = NSPasteboard.general.changeCount
        Task {
            let markdown = await Task.detached(priority: .userInitiated) {
                AILogExportService.formatMarkdownBundle(context)
            }.value
            let writer: (String) -> Void = { text in
                guard self.clipboardGeneration == token, NSPasteboard.general.changeCount == previous else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            if let agent {
                let result = AILogExportService.launch(agent: agent, context: context,
                    preferredTerminalBundleID: terminal, toolLauncher: toolLauncher, installedTools: tools,
                    preparedMarkdown: markdown, clipboardWriter: writer)
                switch result {
                case let .launched(cli, terminalName, _):
                    aiExportStatusMessage = "Launched \(cli.displayName) in \(terminalName)."
                case let .copiedFallback(reason, _): aiExportStatusMessage = reason
                }
            } else if clipboardGeneration == token, NSPasteboard.general.changeCount == previous {
                writer(markdown)
                aiExportStatusMessage = "Copied AI log context bundle to clipboard."
            }
        }
    }

    public func buildAILogExportContext(entrySequenceOverride: UInt64? = nil, displayed: Bool = false) -> AILogExportContext {
        let targets = displayed ? logSession.targets : selectedLogTargets
        let applied = displayed ? projected?.request : nil
        let services: [AILogServiceMetadata] = targets.map { descriptor in
            if let target = descriptor.target {
                switch target {
                case let .hostProcess(pid):
                    let proc = resolveHostProcess(pid: pid)
                    let matchingPort = hostPorts.first(where: { $0.pid == pid || $0.rootPID == pid })
                    let cmd = matchingPort?.rootCommand ?? proc?.commandLine ?? proc?.executablePath
                    let cwd = matchingPort?.rootWorkingDirectory ?? matchingPort?.workingDirectory ?? proc?.workingDirectory
                    return AILogServiceMetadata(
                        name: descriptor.serviceLabel,
                        targetIdentifier: "PID \(pid)",
                        command: cmd,
                        workingDirectory: cwd,
                        ports: proc?.listeningPorts ?? []
                    )
                case let .container(containerID, projectName, serviceName):
                    let container = allConsoleContainers.first { $0.containerID == containerID }
                    let stack = activeComposeStacks.first { $0.projectName == projectName }
                    return AILogServiceMetadata(
                        name: "\(projectName)/\(serviceName)",
                        targetIdentifier: "Container \(containerID)",
                        command: nil,
                        workingDirectory: container?.workingDirectory ?? stack?.workingDirectory,
                        ports: container?.publishedPorts ?? []
                    )
                }
            } else {
                // Stopped saved process with retained logs
                var savedCmd: String?
                var savedCwd: String?
                var savedPorts: [UInt16] = []
                for project in preferences.savedProjects {
                    if let proc = project.processes.first(where: {
                        ConsoleSidebarItem.savedProcess(projectID: project.id, processID: $0.id).id == descriptor.targetID
                    }) {
                        savedCmd = proc.command
                        savedCwd = proc.workingDirectory
                        if let port = proc.port {
                            savedPorts = [port]
                        }
                        break
                    }
                }
                return AILogServiceMetadata(
                    name: descriptor.serviceLabel,
                    targetIdentifier: "Saved (Retained Logs)",
                    command: savedCmd,
                    workingDirectory: savedCwd,
                    ports: savedPorts
                )
            }
        }

        let mutedLabels = targets
            .filter { (applied?.projection.muted ?? mutedLogTargetIDs).contains($0.targetID) }
            .map(\.serviceLabel)

        let filterSummary = AILogFilterSummary(
            searchQuery: applied?.query ?? (displayed ? displayedLogQuery : logSearchQuery),
            searchMode: applied?.projection.mode ?? logSearchMode,
            sourceFilter: applied?.projection.filter ?? logSourceFilter,
            minimumSeverity: applied?.projection.severity ?? minimumLogSeverity,
            mutedServiceLabels: mutedLabels
        )

        return AILogExportContext(
            services: services,
            filters: filterSummary,
            visibleEntries: displayed ? displayedLogEntries : filteredConsoleLogEntries,
            selectedEntryIDs: entrySequenceOverride.map { [$0] } ?? selectedLogEntryIDs,
            exportedAt: dateProvider()
        )
    }

    @discardableResult
    public func copyLogsForAI(
        entrySequenceOverride: UInt64? = nil,
        clipboardWriter: ((String) -> Void)? = nil
    ) -> String {
        let context = buildAILogExportContext(entrySequenceOverride: entrySequenceOverride)
        let markdown = AILogExportService.formatMarkdownBundle(context)
        if let clipboardWriter {
            clipboardWriter(markdown)
        } else {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(markdown, forType: .string)
        }
        aiExportStatusMessage = "Copied AI log context bundle to clipboard."
        return markdown
    }

    @discardableResult
    public func launchAIAgent(
        _ agent: InstalledAIAgentCLI,
        entrySequenceOverride: UInt64? = nil,
        clipboardWriter: ((String) -> Void)? = nil
    ) -> AILogLaunchResult {
        let context = buildAILogExportContext(entrySequenceOverride: entrySequenceOverride)
        let writer = clipboardWriter ?? { text in
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
        let result = AILogExportService.launch(
            agent: agent,
            context: context,
            preferredTerminalBundleID: preferences.preferredTerminalBundleID,
            toolLauncher: toolLauncher,
            installedTools: installedTools,
            clipboardWriter: writer
        )
        switch result {
        case let .launched(cli, terminalName, _):
            aiExportStatusMessage = "Launched \(cli.displayName) in \(terminalName)."
        case let .copiedFallback(reason, _):
            aiExportStatusMessage = reason
        }
        return result
    }

    private func resolveContainerTarget(for port: ListeningPort) -> ConsoleTarget? {
        // Compose port IDs follow `compose:<port>:<containerID>:<serviceName>`
        // and standalone container port IDs follow `compose:<port>:<containerID>`.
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
        if parts.count == 3, parts[0] == "compose", !parts[2].isEmpty {
            let containerID = String(parts[2])
            let standalone = standaloneContainers.first { $0.containerID == containerID }
            let projectName = standalone?.projectName ?? port.composeProjectName ?? "Standalone"
            let serviceName = standalone?.serviceName ?? port.composeServiceName ?? containerID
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
        if let standalone = standaloneContainers.first(where: {
            $0.serviceName == port.composeServiceName || $0.publishedPorts.contains(port.port)
        }) {
            return standalone.target
        }
        return nil
    }

    private func syncLogTargetsIfNeeded(force: Bool = false, resetUIState: Bool = true) {
        let resolved = resolveLogSelection()
        let activeIDSet = Set(resolved.targets.map(\.targetID))
        let nextMuted = mutedLogTargetIDs.intersection(activeIDSet)
        if nextMuted != mutedLogTargetIDs {
            mutedLogTargetIDs = nextMuted
        }

        let stamps = resolved.replay.map { ReplayStamp($0.process) }
        if !force && resolved.targets == lastDispatchedLogTargets && stamps == lastDispatchedReplay {
            return
        }

        lastDispatchedLogTargets = resolved.targets
        lastDispatchedReplay = stamps

        if resetUIState {
            logSourceFilter = .all
            isLogTailPaused = false
            selectedLogEntryIDs.removeAll()
            lastSelectedLogEntryID = nil
            expandedStructuredLogEntryIDs.removeAll()
            expandedStructuredViewModes.removeAll()
            activeSearchMatchIndex = 0
            aiExportStatusMessage = nil
        }

        logTargetTask?.cancel()
        let requestID = UUID()
        logRequestID = requestID
        clearEpoch = 0
        let procsSnapshot = self.supervisedProcesses
        let targetsSnapshot = resolved.targets
        let retainedSnapshot = resolved.replay.flatMap { descriptor, process in
            process.logLines.map { line in
                LogEntry(sequence: 0, timestamp: process.startedAt, source: .supervised,
                         severity: .default, message: line, targetID: descriptor.targetID,
                         serviceLabel: descriptor.serviceLabel, serviceColorIndex: descriptor.colorIndex)
            }
        }
        replayConstructionCount += retainedSnapshot.count
        let hasLiveTargets = targetsSnapshot.contains { $0.target != nil }
        isAttachingLogStream = hasLiveTargets && retainedSnapshot.isEmpty
        let skipUnified = processLogsOnly
        logTargetTask = Task { [weak self] in
            guard let self else { return }
            await self.ensureLogServiceCallbackConfigured()
            guard !Task.isCancelled else { return }
            await self.processLogService.setIncludeUnifiedLog(!skipUnified)
            guard !Task.isCancelled else { return }
            ConsoleTrace.event("StreamBegin")
            await self.processLogService.selectTargets(
                targetsSnapshot,
                supervisedProcesses: procsSnapshot,
                retainedEntries: retainedSnapshot,
                requestID: requestID
            )
        }
    }

    private func ensureLogServiceCallbackConfigured() async {
        guard !logServiceCallbackConfigured else { return }
        logServiceCallbackConfigured = true
        let delivery = LogDelivery { [weak self] snapshot in
            guard let self, let requestID = self.logRequestID,
                  snapshot.requestID == requestID, snapshot.clearEpoch == self.clearEpoch,
                  self.lastDispatchedLogTargets.map(\.targetID) == snapshot.targets.map(\.targetID)
            else { return }
            ConsoleTrace.event("StreamUpdate")
            self.logSession = snapshot
            #if CONSOLE_BENCHMARK
            ConsoleTrace.sample("Applied", snapshot.lastSequence ?? 0, snapshot.entryCount)
            #endif
        }
        await processLogService.setOnUpdate { delivery.submit($0) }
    }

    private func ensureSupervisorCallbackConfigured() async {
        guard !supervisorCallbackConfigured else { return }
        supervisorCallbackConfigured = true
        await supervisor.setOutputHandler { [weak processLogService] id, startedAt, lines, total in
            await processLogService?.appendSupervisedOutput(id: id, startedAt: startedAt, lines: lines, total: total)
        }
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

private struct LogNoteAnalysisCache {
    var values: [UUID: LogNotePreparedAnalysis] = [:]

    static func prepare(_ notes: [LogNoteEntry], referenceDate: Date) -> [UUID: LogNotePreparedAnalysis] {
        Dictionary(uniqueKeysWithValues: notes.map { note in
            (note.id, LogNotePreparedAnalysis.analyze(note: note, referenceDate: referenceDate))
        })
    }
}

private final class RuntimeStoreStructuredLogCache: @unchecked Sendable {
    private struct HighlightKey: Hashable {
        let sequence: UInt64
        let mode: StructuredLogExpandedMode
        let query: String
        let activeMatchIndex: Int?
    }

    private var badgeCache: [UInt64: StructuredLogBadgeInfo?] = [:]
    private var parsedCache: [UInt64: ParsedStructuredLogContent?] = [:]
    private var nestedJSONCache: [UInt64: (formatted: String, tokens: [StructuredToken])?] = [:]
    private var highlightedCache: [HighlightKey: AttributedString] = [:]
    private let maxCapacity = 12_000
    private let maxHighlightCapacity = 512

    func badgeInfo(for entry: LogEntry) -> StructuredLogBadgeInfo? {
        if let cached = badgeCache[entry.sequence] {
            return cached
        }
        if badgeCache.count >= maxCapacity {
            badgeCache.removeAll(keepingCapacity: true)
        }
        let info = LogStructuredContentParser.detectBadgeInfo(in: entry.message)
        badgeCache[entry.sequence] = info
        return info
    }

    func parse(_ entry: LogEntry) -> ParsedStructuredLogContent? {
        if let cached = parsedCache[entry.sequence] {
            return cached
        }
        if parsedCache.count >= maxCapacity {
            parsedCache.removeAll(keepingCapacity: true)
        }
        let parsed = LogStructuredContentParser.parse(entry.message)
        parsedCache[entry.sequence] = parsed
        return parsed
    }

    func expandedNestedJSON(
        for entry: LogEntry,
        rawJSON: String
    ) -> (formatted: String, tokens: [StructuredToken])? {
        if let cached = nestedJSONCache[entry.sequence] {
            return cached
        }
        if nestedJSONCache.count >= maxCapacity {
            nestedJSONCache.removeAll(keepingCapacity: true)
        }
        let expanded = LogStructuredContentParser.formatJSONWithExpandedNestedStrings(rawJSON)
        nestedJSONCache[entry.sequence] = expanded
        return expanded
    }

    func highlightedString(
        sequence: UInt64,
        mode: StructuredLogExpandedMode,
        tokens: [StructuredToken],
        query: String,
        activeMatchIndex: Int?,
        colorForToken: (StructuredTokenKind) -> Color
    ) -> AttributedString {
        let key = HighlightKey(
            sequence: sequence,
            mode: mode,
            query: query,
            activeMatchIndex: activeMatchIndex
        )
        if let cached = highlightedCache[key] {
            return cached
        }
        if highlightedCache.count >= maxHighlightCapacity {
            highlightedCache.removeAll(keepingCapacity: true)
        }
        let built = LogSearchHighlighter.highlightedStructuredString(
            tokens: tokens,
            query: query,
            activeMatchIndex: activeMatchIndex,
            colorForToken: colorForToken
        )
        highlightedCache[key] = built
        return built
    }
}

final class RuntimeStoreFilteredLogCache {
    private struct Params: Equatable {
        let query: String
        let sourceFilter: LogSourceFilter
        let minimumSeverity: LogSeverity
        let mutedIDs: Set<String>
        let processOnly: Bool
        let hasDirectProcessSources: Bool
    }

    private var lastParams: Params?
    private var lastCount = 0
    private var lastFirstSeq: UInt64?
    private var lastLastSeq: UInt64?
    private var lastResult: [LogEntry] = []
    private var visible = LogPages<LogEntry>()

    func resolve(
        entries: [LogEntry],
        logSearchQuery: String,
        logSearchMode: LogSearchMode,
        logSourceFilter: LogSourceFilter,
        minimumLogSeverity: LogSeverity,
        mutedLogTargetIDs: Set<String>,
        processLogsOnly: Bool,
        hasDirectProcessSources: Bool,
        hasUnifiedSource: Bool
    ) -> [LogEntry] {
        let trimmed = logSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let isFilterQueryActive = logSearchMode == .filter && !trimmed.isEmpty

        // O(1) fast path when no filters are active
        if mutedLogTargetIDs.isEmpty
            && minimumLogSeverity == .debug
            && logSourceFilter == .all
            && (!processLogsOnly || !hasUnifiedSource)
            && !isFilterQueryActive {
            return entries
        }

        let params = Params(
            query: isFilterQueryActive ? trimmed : "",
            sourceFilter: logSourceFilter,
            minimumSeverity: minimumLogSeverity,
            mutedIDs: mutedLogTargetIDs,
            processOnly: processLogsOnly,
            hasDirectProcessSources: hasDirectProcessSources
        )
        let firstSeq = entries.first?.sequence
        let lastSeq = entries.last?.sequence

        if lastParams == params {
            if lastCount == entries.count && lastFirstSeq == firstSeq && lastLastSeq == lastSeq {
                return lastResult
            }
            // Incremental path: only filter entries appended since the last resolve.
            if let prevLast = lastLastSeq, let firstSeq, let lastSeq, prevLast <= lastSeq,
               let anchor = Self.indexOfSequence(prevLast, in: entries) {
                let expired = visible.prefix { $0.sequence < firstSeq }.count
                visible.trim(to: visible.count - expired)
                let tailStart = anchor + 1
                if tailStart < entries.count {
                    for entry in entries[tailStart...] where Self.matches(
                        entry,
                        trimmed: trimmed,
                        isFilterQueryActive: isFilterQueryActive,
                        params: params
                    ) {
                        visible.append(entry)
                    }
                }
                store(params: params, entries: entries, result: Array(visible))
                return lastResult
            }
        }

        var filtered = [LogEntry]()
        for (i, entry) in entries.enumerated() {
            if i.isMultiple(of: 128), Task.isCancelled { return [] }
            if Self.matches(entry, trimmed: trimmed, isFilterQueryActive: isFilterQueryActive, params: params) {
                filtered.append(entry)
            }
        }
        visible = LogPages()
        for entry in filtered { visible.append(entry) }
        store(params: params, entries: entries, result: filtered)
        return filtered
    }

    private func store(params: Params, entries: [LogEntry], result: [LogEntry]) {
        lastParams = params
        lastCount = entries.count
        lastFirstSeq = entries.first?.sequence
        lastLastSeq = entries.last?.sequence
        lastResult = result
    }

    private static func indexOfSequence(_ seq: UInt64, in entries: [LogEntry]) -> Int? {
        var lo = 0
        var hi = entries.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let v = entries[mid].sequence
            if v == seq { return mid }
            if v < seq { lo = mid + 1 } else { hi = mid - 1 }
        }
        return nil
    }

    private static func matches(
        _ entry: LogEntry,
        trimmed: String,
        isFilterQueryActive: Bool,
        params: Params
    ) -> Bool {
        if let targetID = entry.targetID, params.mutedIDs.contains(targetID) {
            return false
        }
        guard entry.severity >= params.minimumSeverity else { return false }
        if params.processOnly, entry.source == .unifiedLog {
            if params.hasDirectProcessSources {
                return false
            }
            if let sub = entry.subsystem?.lowercased(), sub.hasPrefix("com.apple.") {
                return false
            }
        }
        if case let .specific(expectedSource) = params.sourceFilter, entry.source != expectedSource {
            return false
        }
        guard isFilterQueryActive else { return true }
        func contains(_ value: String?) -> Bool {
            guard let value else { return false }
            return (value as NSString).range(of: trimmed, options: .caseInsensitive).location != NSNotFound
        }
        if contains(entry.message) || contains(entry.subsystem) || contains(entry.category) ||
            contains(entry.source.displayName) || contains(entry.serviceLabel) { return true }
        return false
    }
}

final class RuntimeStoreSearchIndexCache {
    struct Projection: Equatable, Sendable {
        let request: UUID?
        let sources: [LogSourceKind]
        let muted: Set<String>
        let filter: LogSourceFilter
        let severity: LogSeverity
        let processOnly: Bool
        let mode: LogSearchMode
    }
    private(set) var buildCount = 0
    private(set) var inspected = 0
    private struct Key: Equatable {
        let projection: Projection
        let count: Int
        let firstSeq: UInt64?
        let lastSeq: UInt64?
        let query: String
        let expandedIDs: Set<UInt64>
        let expandedModes: [UInt64: StructuredLogExpandedMode]
    }

    private var lastKey: Key?
    private var lastIndex = LogSearchIndex()

    func resolve(
        projection: Projection,
        entries: [LogEntry],
        query: String,
        expandedIDs: Set<UInt64>,
        expandedModes: [UInt64: StructuredLogExpandedMode],
        initialCounts: [Int]? = nil,
        payloadProvider: () -> [UInt64: String]
    ) -> LogSearchIndex {
        let key = Key(
            projection: projection,
            count: entries.count,
            firstSeq: entries.first?.sequence,
            lastSeq: entries.last?.sequence,
            query: query,
            expandedIDs: expandedIDs,
            expandedModes: expandedModes
        )
        if lastKey == key {
            return lastIndex
        }
        buildCount += 1
        let payloads = expandedIDs.isEmpty ? [:] : payloadProvider()
        let expandedCounts = payloads.mapValues { LogSearchHighlighter.matchRanges(in: $0, query: query).count }
        var index = LogSearchIndex()
        var start = 0
        if let old = lastKey, old.projection == projection, old.query == query,
           let previous = old.lastSeq, let first = key.firstSeq, first <= previous {
            // All retained records are immutable and ordered by session sequence.
            var hi = entries.count
            while start < hi {
                let mid = (start + hi) / 2
                if entries[mid].sequence <= previous { start = mid + 1 } else { hi = mid }
            }
            index = lastIndex
            let changed = old.expandedIDs.union(expandedIDs).filter {
                old.expandedIDs.contains($0) != expandedIDs.contains($0) ||
                old.expandedModes[$0] != expandedModes[$0]
            }
            index.roll(first: first, changed: changed, expandedCounts: expandedCounts)
        }
        for i in start..<entries.count {
            let entry = entries[i]
            if inspected.isMultiple(of: 128), Task.isCancelled { return LogSearchIndex() }
            inspected += 1
            let count = initialCounts?[i] ?? LogSearchHighlighter.matchRanges(in: entry.message, query: query).count
            index.append(.init(id: entry.sequence, message: count, expanded: expandedCounts[entry.sequence] ?? 0))
        }
        lastKey = key
        lastIndex = index
        return index
    }
}
