import Foundation
import os

/// Compatibility readers share a single materialization per immutable revision.
private final class SnapshotEntries: Sendable, Equatable {
    let pages: LogPages<LogEntry>
    let cached = OSAllocatedUnfairLock(initialState: [LogEntry]?.none)
    init(_ pages: LogPages<LogEntry>) { self.pages = pages }
    var array: [LogEntry] {
        cached.withLock { value in
            if let value { return value }
            let rows = Array(pages)
            value = rows
            return rows
        }
    }
    static func == (lhs: SnapshotEntries, rhs: SnapshotEntries) -> Bool {
        lhs === rhs || lhs.pages == rhs.pages
    }
}

public struct ProcessLogSessionSnapshot: Equatable, Sendable {
    // Identifies the selection even when reopening the same PID.
    var requestID: UUID?
    public var sessionID: UUID? { requestID }
    var clearEpoch: UInt64 = 0
    public var target: ConsoleTarget?
    public var targets: [ProcessLogTargetDescriptor]
    private var storage = SnapshotEntries(LogPages())
    var pages: LogPages<LogEntry> {
        get { storage.pages }
        set { storage = SnapshotEntries(newValue) }
    }
    public var entryCount: Int { storage.pages.count }
    public var lastSequence: UInt64? { storage.pages.last?.sequence }
    public var entries: [LogEntry] {
        get { storage.array }
        set {
            var pages = LogPages<LogEntry>()
            for row in newValue { pages.append(row) }
            storage = SnapshotEntries(pages)
        }
    }
    public internal(set) var revision: UInt64 = 0
    public var activeSources: [LogSourceKind]
    public var statusMessages: [String]
    public var streamInspection: ProcessLogDescriptorInspection?
    public var attachedTTYPath: String?
    public var isStreaming: Bool
    public var isAttaching: Bool

    public init(
        target: ConsoleTarget? = nil,
        targets: [ProcessLogTargetDescriptor] = [],
        entries: [LogEntry] = [],
        activeSources: [LogSourceKind] = [],
        statusMessages: [String] = [],
        streamInspection: ProcessLogDescriptorInspection? = nil,
        attachedTTYPath: String? = nil,
        isStreaming: Bool = false,
        isAttaching: Bool = false
    ) {
        self.target = target
        self.targets = targets
        self.activeSources = activeSources
        self.statusMessages = statusMessages
        self.streamInspection = streamInspection
        self.attachedTTYPath = attachedTTYPath
        self.isStreaming = isStreaming
        self.isAttaching = isAttaching
        if !entries.isEmpty { self.entries = entries }
    }
}

public actor ProcessLogService {
    public static let defaultMaxEntries = 5_000
    public static let multiTargetMaxEntries = 10_000
    public static let defaultFlushInterval: TimeInterval = 0.025

    private let portProbe: any PortProbing
    private let unifiedLogStreamer: any UnifiedLogStreaming
    private let fileTailer: any FileLogTailing
    private let dockerRunner: any DockerCLIRunning
    private let supervisor: ProcessSupervisor?
    public let maxEntries: Int
    public let flushInterval: TimeInterval
    public let attachTimeout: TimeInterval

    private var onUpdateHandler: (@Sendable (ProcessLogSessionSnapshot) -> Void)?

    private var currentTarget: ConsoleTarget?
    private var currentTargets: [ProcessLogTargetDescriptor] = []
    private var sessionToken = UUID()
    private var requestID: UUID?
    private var clearEpoch: UInt64 = 0
    private var nextSequence: UInt64 = 1

    private var entries = LogPages<LogEntry>()
    private var revision: UInt64 = 0
    // Keep raw chunks until flush. A build can overwrite the entire visible tail
    // several times within one frame, so avoid formatting discarded lines.
    private enum Batch {
        case ready([LogEntry])
        case output(ArraySlice<String>, ProcessLogTargetDescriptor, Date, UInt64)

        var count: Int {
            switch self {
            case .ready(let entries): return entries.count
            case .output(let lines, _, _, _): return lines.count
            }
        }
    }
    private var pending: ArraySlice<Batch> = []
    private var pendingCount = 0
    private(set) var pendingHighWater = 0
    private var activeSources: [LogSourceKind] = []
    private var statusMessages: [String] = []
    private var streamInspection: ProcessLogDescriptorInspection?
    private var attachedTTYPath: String?
    private var isStreaming: Bool = false
    private var isAttaching: Bool = false
    private var pendingAttachTargetIDs: Set<String> = []

    private var trackedSupervisedByTargetID: [String: (supervisedID: String, startedAt: Date, totalAppended: UInt64)] = [:]
    private var activeDockerTargetIDs: Set<String> = []
    private var hasHostStreamTargets: Bool = false
    private var includeUnifiedLog: Bool = true

    private var activeTasks: [Task<Void, Never>] = []
    private var flushTask: Task<Void, Never>?

    private var effectiveMaxEntries: Int {
        if currentTargets.count > 1 && maxEntries == Self.defaultMaxEntries {
            return Self.multiTargetMaxEntries
        }
        return maxEntries
    }

    public init(
        portProbe: any PortProbing = PortProbe(),
        unifiedLogStreamer: any UnifiedLogStreaming = SystemUnifiedLogStreamer(),
        fileTailer: any FileLogTailing = DiskFileLogTailer(),
        dockerRunner: any DockerCLIRunning = SystemDockerCLIRunner(),
        supervisor: ProcessSupervisor? = nil,
        maxEntries: Int = ProcessLogService.defaultMaxEntries,
        flushInterval: TimeInterval = ProcessLogService.defaultFlushInterval,
        attachTimeout: TimeInterval = 0.5
    ) {
        self.portProbe = portProbe
        self.unifiedLogStreamer = unifiedLogStreamer
        self.fileTailer = fileTailer
        self.dockerRunner = dockerRunner
        self.supervisor = supervisor
        self.maxEntries = max(1, maxEntries)
        self.flushInterval = max(0.005, flushInterval)
        self.attachTimeout = max(0.01, attachTimeout)
    }

    /// When false, the noisy macOS unified-log (os_log) stream is not started; only process output is tailed.
    public func setIncludeUnifiedLog(_ include: Bool) {
        self.includeUnifiedLog = include
    }

    public func setOnUpdate(_ handler: (@Sendable (ProcessLogSessionSnapshot) -> Void)?) {
        self.onUpdateHandler = handler
    }

    public func currentSnapshot() -> ProcessLogSessionSnapshot {
        var snapshot = ProcessLogSessionSnapshot(
            target: currentTarget,
            targets: currentTargets,
            activeSources: activeSources,
            statusMessages: statusMessages,
            streamInspection: streamInspection,
            attachedTTYPath: attachedTTYPath,
            isStreaming: isStreaming,
            isAttaching: isAttaching
        )
        snapshot.pages = entries
        snapshot.revision = revision
        snapshot.clearEpoch = clearEpoch
        snapshot.requestID = requestID
        return snapshot
    }

    public func selectTarget(
        _ target: ConsoleTarget?,
        supervisedProcesses: [SupervisedProcess] = []
    ) async {
        guard let target else {
            await selectTargets([], supervisedProcesses: supervisedProcesses)
            return
        }
        let descriptor = ProcessLogTargetDescriptor(
            target: target,
            targetID: target.id,
            serviceLabel: Self.defaultServiceLabel(for: target),
            colorIndex: 0
        )
        await selectTargets([descriptor], supervisedProcesses: supervisedProcesses)
    }

    public func selectTargets(
        _ targets: [ProcessLogTargetDescriptor],
        supervisedProcesses: [SupervisedProcess] = [],
        retainedEntries: [LogEntry] = [],
        requestID: UUID? = nil
    ) async {
        guard !Task.isCancelled else { return }
        self.requestID = requestID
        clearEpoch = 0
        cancelActiveStreams()
        sessionToken = UUID()
        let token = sessionToken

        var preMatchedByTargetID: [String: SupervisedProcess] = [:]
        let targets = targets.map { original in
            var descriptor = original
            if case let .hostProcess(pid) = original.target {
                let matched = matchSupervisedProcess(forPID: pid, in: supervisedProcesses)
                if let matched {
                    preMatchedByTargetID[original.targetID] = matched
                    if !descriptor.stdoutOnly && ProcessTreeResolver.usesNodeStdout(matched.command) {
                        descriptor.stdoutOnly = true
                    }
                }
                if !descriptor.stdoutOnly, let info = portProbe.inspectProcess(pid: pid) {
                    descriptor.stdoutOnly = [info.name, info.executablePath, info.commandLine]
                        .contains(where: ProcessTreeResolver.usesNodeStdout)
                }
            }
            return descriptor
        }
        currentTargets = targets
        currentTarget = targets.count == 1 ? targets.first?.target : nil
        entries = LogPages()
        pending = []
        pendingCount = 0
        activeSources.removeAll(keepingCapacity: false)
        statusMessages.removeAll(keepingCapacity: false)
        streamInspection = nil
        attachedTTYPath = nil
        trackedSupervisedByTargetID.removeAll(keepingCapacity: false)
        activeDockerTargetIDs.removeAll(keepingCapacity: false)
        hasHostStreamTargets = false
        pendingAttachTargetIDs.removeAll(keepingCapacity: false)
        isAttaching = false

        let hasLiveTargets = targets.contains { $0.target != nil }
        guard !targets.isEmpty || !retainedEntries.isEmpty else {
            isStreaming = false
            isAttaching = false
            publishSnapshot()
            return
        }

        isStreaming = hasLiveTargets

        var initialEntries: [LogEntry] = []
        if !retainedEntries.isEmpty {
            let strictIDs = Set(targets.filter(\.stdoutOnly).map(\.targetID))
            let mappedRetained = retainedEntries.compactMap { entry -> LogEntry? in
                if entry.targetID.map(strictIDs.contains) ?? !strictIDs.isEmpty {
                    // A matched run seeds its own replay and live watermark below.
                    guard entry.source == .supervised else { return nil }
                    if let id = entry.targetID ?? (targets.count == 1 ? targets.first?.targetID : nil),
                       preMatchedByTargetID[id] != nil { return nil }
                }
                if !activeSources.contains(entry.source) {
                    activeSources.append(entry.source)
                }
                return makeEntry(
                    timestamp: entry.timestamp,
                    source: entry.source,
                    severity: entry.severity,
                    subsystem: entry.subsystem,
                    category: entry.category,
                    message: entry.message,
                    targetID: entry.targetID,
                    serviceLabel: entry.serviceLabel,
                    serviceColorIndex: entry.serviceColorIndex
                )
            }
            initialEntries.append(contentsOf: mappedRetained)
        }

        let isSingleTarget = targets.count == 1
        for descriptor in targets {
            guard case .hostProcess = descriptor.target,
                  let proc = preMatchedByTargetID[descriptor.targetID],
                  trackedSupervisedByTargetID[descriptor.targetID] == nil else {
                continue
            }
            trackedSupervisedByTargetID[descriptor.targetID] = (
                supervisedID: proc.id,
                startedAt: proc.startedAt,
                totalAppended: proc.logBuffer.totalAppendedCount
            )
            if isSingleTarget {
                attachedTTYPath = nil
            }
            appendActiveSource(.supervised, atStart: true)
            let seeded = makeSupervisedEntries(from: proc.logBuffer, descriptor: descriptor)
            initialEntries.append(contentsOf: seeded)
        }

        if !initialEntries.isEmpty {
            isAttaching = false
            pendingAttachTargetIDs.removeAll(keepingCapacity: false)
            enqueueEntries(initialEntries, flushImmediately: true)
        } else {
            isAttaching = hasLiveTargets
            if isAttaching {
                pendingAttachTargetIDs = Set(targets.compactMap { $0.target != nil ? $0.targetID : nil })
            }
            publishSnapshot()
        }

        var hostDescriptors: [(pid: Int32, descriptor: ProcessLogTargetDescriptor)] = []

        for descriptor in targets {
            guard let target = descriptor.target else { continue }
            switch target {
            case let .hostProcess(pid):
                hasHostStreamTargets = true
                hostDescriptors.append((pid: pid, descriptor: descriptor))

            case let .container(containerID, projectName, serviceName):
                activeDockerTargetIDs.insert(descriptor.targetID)
                startDockerContainerStream(
                    containerID: containerID,
                    projectName: projectName,
                    serviceName: serviceName,
                    descriptor: descriptor,
                    token: token
                )
            }
        }

        if hostDescriptors.count == 1, let first = hostDescriptors.first {
            await startHostProcessStreams(
                pid: first.pid,
                descriptor: first.descriptor,
                token: token,
                providedSupervised: supervisedProcesses,
                preMatched: preMatchedByTargetID[first.descriptor.targetID],
                isSingleTarget: isSingleTarget
            )
        } else if hostDescriptors.count > 1 {
            await withTaskGroup(of: Void.self) { group in
                for item in hostDescriptors {
                    let preMatched = preMatchedByTargetID[item.descriptor.targetID]
                    group.addTask {
                        await self.startHostProcessStreams(
                            pid: item.pid,
                            descriptor: item.descriptor,
                            token: token,
                            providedSupervised: supervisedProcesses,
                            preMatched: preMatched,
                            isSingleTarget: false
                        )
                    }
                }
            }
        }
    }

    /// Apply each completed chunk once, even when it overlaps an initial seed
    /// or a later lifecycle snapshot from the supervisor.
    func appendSupervisedOutput(id: String, startedAt: Date? = nil, lines: [String], total: UInt64) {
        for descriptor in currentTargets {
            guard let tracked = trackedSupervisedByTargetID[descriptor.targetID],
                  tracked.supervisedID == id, startedAt == nil || tracked.startedAt == startedAt,
                  total > tracked.totalAppended else { continue }
            let count = min(UInt64(lines.count), total - tracked.totalAppended)
            trackedSupervisedByTargetID[descriptor.targetID] = (id, tracked.startedAt, total)
            guard count > 0 else { continue }
            let first = nextSequence
            nextSequence &+= count
            #if CONSOLE_BENCHMARK
            ConsoleTrace.sample("Accept", nextSequence - 1, Int(count))
            #endif
            enqueue(.output(lines.suffix(Int(count)), descriptor, Date(), first))
        }
    }

    public func notifySupervisedProcesses(_ processes: [SupervisedProcess]) {
        guard !currentTargets.isEmpty else { return }

        for descriptor in currentTargets {
            guard case let .hostProcess(pid) = descriptor.target else { continue }

            let tracked = trackedSupervisedByTargetID[descriptor.targetID]
            let matched: SupervisedProcess?
            if let tracked {
                matched = processes.first { $0.id == tracked.supervisedID && $0.startedAt == tracked.startedAt }
            } else {
                matched = matchSupervisedProcess(forPID: pid, in: processes)
            }
            guard let proc = matched else { continue }

            if tracked == nil {
                trackedSupervisedByTargetID[descriptor.targetID] = (
                    supervisedID: proc.id, startedAt: proc.startedAt,
                    totalAppended: proc.logBuffer.totalAppendedCount
                )
                if currentTargets.count == 1 {
                    attachedTTYPath = nil
                }
                appendActiveSource(.supervised, atStart: true)
                let seeded = makeSupervisedEntries(from: proc.logBuffer, descriptor: descriptor)
                if !seeded.isEmpty {
                    enqueueEntries(seeded, flushImmediately: true)
                } else {
                    publishSnapshot()
                }
                continue
            }

            guard let currentTracked = trackedSupervisedByTargetID[descriptor.targetID] else { continue }
            defer {
                if proc.state == .exited || proc.state == .failed, !pending.isEmpty {
                    flushTask?.cancel()
                    flushTask = nil
                    flushPendingEntries(forcePublish: true)
                }
            }
            let currentTotal = proc.logBuffer.totalAppendedCount
            if currentTotal > currentTracked.totalAppended {
                let newEntries = makeSupervisedEntries(
                    from: proc.logBuffer,
                    startingAt: currentTracked.totalAppended,
                    descriptor: descriptor
                )
                trackedSupervisedByTargetID[descriptor.targetID] = (
                    supervisedID: currentTracked.supervisedID, startedAt: currentTracked.startedAt,
                    totalAppended: currentTotal
                )
                enqueueEntries(newEntries)
            }
        }
    }

    var hasScheduledFlush: Bool { flushTask != nil }

    func clearLogs(request: UUID, epoch: UInt64) {
        guard requestID == request, epoch > clearEpoch else { return }
        clearEpoch = epoch
        clearLogs()
    }

    public func clearLogs() {
        flushTask?.cancel()
        flushTask = nil
        entries = LogPages()
        pending = []
        pendingCount = 0
        isAttaching = false
        pendingAttachTargetIDs.removeAll(keepingCapacity: false)
        publishSnapshot()
    }

    public func stop() {
        requestID = nil
        cancelActiveStreams()
        sessionToken = UUID()
        currentTarget = nil
        currentTargets.removeAll(keepingCapacity: false)
        entries = LogPages()
        pending = []
        pendingCount = 0
        activeSources.removeAll(keepingCapacity: false)
        statusMessages.removeAll(keepingCapacity: false)
        streamInspection = nil
        attachedTTYPath = nil
        trackedSupervisedByTargetID.removeAll(keepingCapacity: false)
        activeDockerTargetIDs.removeAll(keepingCapacity: false)
        hasHostStreamTargets = false
        isStreaming = false
        isAttaching = false
        pendingAttachTargetIDs.removeAll(keepingCapacity: false)
        publishSnapshot()
    }

    // MARK: - Stream Setup

    private func startHostProcessStreams(
        pid: Int32,
        descriptor: ProcessLogTargetDescriptor,
        token: UUID,
        providedSupervised: [SupervisedProcess],
        preMatched: SupervisedProcess? = nil,
        isSingleTarget: Bool
    ) async {
        guard sessionToken == token, !Task.isCancelled else { return }
        var matchedSupervised = preMatched ?? matchSupervisedProcess(forPID: pid, in: providedSupervised)
        if let supervisor {
            if let tracked = trackedSupervisedByTargetID[descriptor.targetID],
               let current = await supervisor.supervisedProcess(id: tracked.supervisedID),
               current.startedAt == tracked.startedAt {
                guard self.sessionToken == token, !Task.isCancelled else { return }
                matchedSupervised = current
                if current.logBuffer.totalAppendedCount > tracked.totalAppended {
                    let delta = makeSupervisedEntries(
                        from: current.logBuffer,
                        startingAt: tracked.totalAppended,
                        descriptor: descriptor
                    )
                    trackedSupervisedByTargetID[descriptor.targetID] = (
                        supervisedID: tracked.supervisedID,
                        startedAt: tracked.startedAt,
                        totalAppended: current.logBuffer.totalAppendedCount
                    )
                    if !delta.isEmpty {
                        enqueueEntries(delta, flushImmediately: true)
                    }
                }
            } else {
                let supervisorProcs = await supervisor.allSupervisedProcesses()
                guard self.sessionToken == token, !Task.isCancelled else { return }
                matchedSupervised = matchSupervisedProcess(forPID: pid, in: supervisorProcs) ?? matchedSupervised
            }
        }

        var resolvedDescriptor = descriptor
        if let proc = matchedSupervised, !resolvedDescriptor.stdoutOnly, ProcessTreeResolver.usesNodeStdout(proc.command) {
            resolvedDescriptor.stdoutOnly = true
            if let index = currentTargets.firstIndex(where: { $0.id == resolvedDescriptor.id }) {
                currentTargets[index] = resolvedDescriptor
            }
        }
        let descriptor = resolvedDescriptor

        if let proc = matchedSupervised, trackedSupervisedByTargetID[descriptor.targetID] == nil {
            trackedSupervisedByTargetID[descriptor.targetID] = (
                supervisedID: proc.id, startedAt: proc.startedAt,
                totalAppended: proc.logBuffer.totalAppendedCount
            )
            if isSingleTarget {
                attachedTTYPath = nil
            }
            appendActiveSource(.supervised, atStart: true)
            let seeded = makeSupervisedEntries(from: proc.logBuffer, descriptor: descriptor)
            if !seeded.isEmpty {
                enqueueEntries(seeded, flushImmediately: true)
            }
        }
        if matchedSupervised != nil && descriptor.stdoutOnly {
            completeTargetAttach(descriptor.targetID, token: token, publishIfUnchanged: isAttaching)
            return
        }
        // Establish the replay watermark before suspending for unrelated descriptor work.
        let probe = self.portProbe
        let openFiles = await Task.detached(priority: .utility) {
            probe.inspectOpenFiles(pid: pid)
        }.value

        guard self.sessionToken == token, !Task.isCancelled else { return }

        let inspection = ProcessLogDescriptorInspection.inspect(openFiles: openFiles)
        if isSingleTarget {
            self.streamInspection = inspection
        }

        if isSingleTarget && trackedSupervisedByTargetID[descriptor.targetID] == nil {
            attachedTTYPath = descriptor.stdoutOnly ? inspection.stdout.ttyPath : inspection.attachedTTYPath
        }

        var paths = inspection.readableLogFilePaths
        if descriptor.stdoutOnly {
            // Only a separate FD 1 file can represent stdout outside supervision.
            paths = paths.filter { path in
                trackedSupervisedByTargetID[descriptor.targetID] == nil
                    && path == inspection.stdout.regularFilePath
                    && inspection.stderr.regularFilePath.map { CanonicalPath.resolve($0) != CanonicalPath.resolve(path) } != false
            }
            if paths.isEmpty && trackedSupervisedByTargetID[descriptor.targetID] == nil && attachedTTYPath == nil {
                appendStatusMessage("Stdout unavailable. Launch this command under Porthole supervision to capture it.",
                                    descriptor: isSingleTarget ? nil : descriptor)
            }
        }
        for path in paths {
            let source = LogSourceKind.file(path: path)
            appendActiveSource(source)
            let tailer = self.fileTailer
            let task = Task { [weak self] in
                await tailer.consumeFile(path: path) { [weak self] event in
                    if Task.isCancelled { return }
                    await self?.handleFileTailEvent(
                        event,
                        source: source,
                        descriptor: descriptor,
                        token: token
                    )
                }
            }
            activeTasks.append(task)
        }

        let hasDirectProcessSource = (matchedSupervised != nil) || !inspection.readableLogFilePaths.isEmpty
        guard !descriptor.stdoutOnly && (includeUnifiedLog || (isSingleTarget && !hasDirectProcessSource)) else {
            completeTargetAttach(descriptor.targetID, token: token, publishIfUnchanged: true)
            return
        }
        appendActiveSource(.unifiedLog)
        publishSnapshot()
        let streamer = self.unifiedLogStreamer
        let unifiedTask = Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    let recent = await streamer.fetchRecentEntries(pid: pid, lastWindow: "2m")
                    if Task.isCancelled { return }
                    await self?.handleUnifiedBackfill(
                        recent.entries,
                        statusNote: recent.statusNote,
                        descriptor: descriptor,
                        isSingleTarget: isSingleTarget,
                        token: token
                    )
                    await self?.completeTargetAttach(descriptor.targetID, token: token)
                }
                group.addTask {
                    await streamer.consumeLive(pid: pid) { [weak self] events in
                        guard !Task.isCancelled else { return }
                        await self?.handleUnifiedLiveEvents(
                            events,
                            pid: pid,
                            descriptor: descriptor,
                            isSingleTarget: isSingleTarget,
                            token: token
                        )
                    }
                }
            }
        }
        activeTasks.append(unifiedTask)
    }

    private func startDockerContainerStream(
        containerID: String,
        projectName: String,
        serviceName: String,
        descriptor: ProcessLogTargetDescriptor,
        token: UUID
    ) {
        appendActiveSource(.docker)
        let runner = self.dockerRunner
        let isSingleTarget = currentTargets.count == 1
        let task = Task { [weak self] in
            guard let dockerPath = runner.resolveDockerExecutable() else {
                await self?.handleDockerStatus(
                    "Docker CLI was not found on this Mac.",
                    finished: true,
                    descriptor: descriptor,
                    isSingleTarget: isSingleTarget,
                    token: token
                )
                return
            }

            do {
                try await runner.consumeLogs(executable: dockerPath, arguments: ["logs", "--tail", "400", "-f", containerID]) { [weak self] lines in
                    guard !Task.isCancelled else { return }
                    await self?.handleDockerLines(
                        lines,
                        projectName: projectName,
                        serviceName: serviceName,
                        descriptor: descriptor,
                        token: token
                    )
                }
                if !Task.isCancelled {
                    await self?.handleDockerStatus(
                        nil,
                        finished: true,
                        descriptor: descriptor,
                        isSingleTarget: isSingleTarget,
                        token: token
                    )
                }
            } catch {
                if !Task.isCancelled {
                    await self?.handleDockerStatus(
                        "Container log stream unavailable: \(error.localizedDescription)",
                        finished: true,
                        descriptor: descriptor,
                        isSingleTarget: isSingleTarget,
                        token: token
                    )
                }
            }
        }
        activeTasks.append(task)
        if isAttaching {
            let timeoutNs = UInt64(attachTimeout * 1_000_000_000)
            let timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: timeoutNs)
                guard !Task.isCancelled else { return }
                await self?.completeTargetAttach(descriptor.targetID, token: token)
            }
            activeTasks.append(timeoutTask)
        }
        publishSnapshot()
    }

    // MARK: - Event Handlers

    private func handleFileTailEvent(
        _ event: FileLogTailEvent,
        source: LogSourceKind,
        descriptor: ProcessLogTargetDescriptor,
        token: UUID
    ) {
        guard self.sessionToken == token else { return }
        switch event {
        case let .lines(lines):
            let newEntries = lines.map {
                makeEntry(source: source, severity: .default, message: $0, descriptor: descriptor)
            }
            enqueueEntries(newEntries)
        case let .status(note):
            appendStatusMessage(note, descriptor: descriptor)
            publishSnapshot()
        }
    }

    private func handleUnifiedBackfill(
        _ payloads: [UnifiedLogEntryPayload],
        statusNote: String?,
        descriptor: ProcessLogTargetDescriptor,
        isSingleTarget: Bool,
        token: UUID
    ) {
        guard self.sessionToken == token else { return }
        if !payloads.isEmpty {
            let mapped = payloads.map { payload in
                makeEntry(
                    timestamp: payload.timestamp,
                    source: .unifiedLog,
                    severity: payload.severity,
                    subsystem: payload.subsystem,
                    category: payload.category,
                    message: payload.message,
                    descriptor: descriptor
                )
            }
            enqueueEntries(mapped, flushImmediately: true)
        }
        if let statusNote, !statusNote.isEmpty {
            if isSingleTarget {
                appendStatusMessage(statusNote)
            }
            publishSnapshot()
        }
    }

    private func handleUnifiedLiveEvents(
        _ events: [UnifiedLogStreamEvent],
        pid: Int32,
        descriptor: ProcessLogTargetDescriptor,
        isSingleTarget: Bool,
        token: UUID
    ) {
        guard self.sessionToken == token else { return }
        let emptyNote = "No recent Unified Log entries recorded for PID \(pid)."
        let entries = events.compactMap { event -> LogEntry? in
            switch event {
            case let .entry(payload):
                return makeEntry(timestamp: payload.timestamp, source: .unifiedLog,
                                 severity: payload.severity, subsystem: payload.subsystem,
                                 category: payload.category, message: payload.message, descriptor: descriptor)
            case let .status(note):
                appendStatusMessage(note, descriptor: isSingleTarget ? nil : descriptor)
                publishSnapshot()
                return nil
            }
        }
        if !entries.isEmpty {
            statusMessages.removeAll { $0 == emptyNote }
            enqueueEntries(entries)
        }
    }

    private func handleDockerLines(
        _ lines: [String],
        projectName: String,
        serviceName: String,
        descriptor: ProcessLogTargetDescriptor,
        token: UUID
    ) {
        guard self.sessionToken == token else { return }
        enqueueEntries(lines.map { line in
            makeEntry(source: .docker, severity: .default, subsystem: projectName,
                      category: serviceName, message: line, descriptor: descriptor)
        })
    }

    private func handleDockerStatus(
        _ message: String?,
        finished: Bool,
        descriptor: ProcessLogTargetDescriptor,
        isSingleTarget: Bool,
        token: UUID
    ) {
        guard self.sessionToken == token else { return }
        if let message, !message.isEmpty {
            appendStatusMessage(message, descriptor: isSingleTarget ? nil : descriptor)
        }
        if finished {
            activeDockerTargetIDs.remove(descriptor.targetID)
            pendingAttachTargetIDs.remove(descriptor.targetID)
            if pendingAttachTargetIDs.isEmpty {
                isAttaching = false
            }
            flushPendingEntries(forcePublish: true)
            if activeDockerTargetIDs.isEmpty && !hasHostStreamTargets {
                isStreaming = false
            }
        }
        publishSnapshot()
    }

    // MARK: - Ring Buffer & Batching

    private func makeSupervisedEntries(
        from buffer: LogRingBuffer,
        startingAt minID: UInt64 = 0,
        descriptor: ProcessLogTargetDescriptor
    ) -> [LogEntry] {
        let retained = buffer.retainedIDs
        let startID = max(retained.lowerBound, minID)
        guard startID < retained.upperBound else { return [] }
        let now = Date()
        let formattedNow = LogTimestampFormatter.format(now)
        var batch: [LogEntry] = []
        batch.reserveCapacity(Int(retained.upperBound - startID))
        for lineID in startID..<retained.upperBound {
            batch.append(
                makeEntry(
                    timestamp: now,
                    formattedTimestamp: formattedNow,
                    source: .supervised,
                    severity: .default,
                    message: buffer[lineID: lineID],
                    descriptor: descriptor
                )
            )
        }
        return batch
    }

    private func makeEntry(
        timestamp: Date = Date(),
        formattedTimestamp: String? = nil,
        source: LogSourceKind,
        severity: LogSeverity,
        subsystem: String? = nil,
        category: String? = nil,
        message: String,
        descriptor: ProcessLogTargetDescriptor
    ) -> LogEntry {
        makeEntry(
            timestamp: timestamp,
            formattedTimestamp: formattedTimestamp,
            source: source,
            severity: severity,
            subsystem: subsystem,
            category: category,
            message: message,
            targetID: descriptor.targetID,
            serviceLabel: descriptor.serviceLabel,
            serviceColorIndex: descriptor.colorIndex
        )
    }

    private func makeEntry(
        timestamp: Date = Date(),
        formattedTimestamp: String? = nil,
        source: LogSourceKind,
        severity: LogSeverity,
        subsystem: String? = nil,
        category: String? = nil,
        message: String,
        targetID: String? = nil,
        serviceLabel: String? = nil,
        serviceColorIndex: Int? = nil
    ) -> LogEntry {
        let seq = nextSequence
        nextSequence &+= 1
        return LogEntry(
            sequence: seq,
            timestamp: timestamp,
            formattedTimestamp: formattedTimestamp,
            source: source,
            severity: severity,
            subsystem: subsystem,
            category: category,
            message: message,
            targetID: targetID,
            serviceLabel: serviceLabel,
            serviceColorIndex: serviceColorIndex
        )
    }

    private func enqueueEntries(_ newEntries: [LogEntry], flushImmediately: Bool = false) {
        guard !newEntries.isEmpty else { return }
        enqueue(.ready(newEntries), flushImmediately: flushImmediately)
    }

    private func enqueue(_ batch: Batch, flushImmediately: Bool = false) {
        pending.append(batch)
        pendingCount += batch.count
        let cap = effectiveMaxEntries
        while let first = pending.first, pendingCount - first.count >= cap {
            pendingCount -= pending.removeFirst().count
        }
        pendingHighWater = max(pendingHighWater, pendingCount)
        // ArraySlice retains its backing storage. Compact amortized, including
        // during a burst longer than the entire retention window.
        if pending.startIndex >= pending.count {
            pending = Array(pending)[...]
        }
        if flushImmediately {
            flushTask?.cancel()
            flushTask = nil
            flushPendingEntries(forcePublish: true)
            return
        }

        if flushTask == nil {
            let intervalNs = UInt64(flushInterval * 1_000_000_000)
            let token = sessionToken
            flushTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: intervalNs)
                guard !Task.isCancelled else { return }
                await self?.flushIfCurrentSession(token: token)
            }
        }
    }

    private func flushIfCurrentSession(token: UUID) {
        guard self.sessionToken == token else { return }
        flushTask = nil
        flushPendingEntries(forcePublish: true)
    }

    private func flushPendingEntries(forcePublish: Bool) {
        guard !pending.isEmpty else {
            if forcePublish { publishSnapshot() }
            return
        }
        let cap = effectiveMaxEntries
        let keep = max(0, cap - pendingCount)
        entries.trim(to: keep)
        var skip = max(0, pendingCount - cap)
        for batch in pending {
            switch batch {
            case .ready(let prepared):
                for row in prepared.dropFirst(skip) { entries.append(row) }
            case let .output(lines, descriptor, timestamp, first):
                var sequence = first &+ UInt64(skip)
                let formattedTimestamp = LogTimestampFormatter.format(timestamp)
                for line in lines.dropFirst(skip) {
                    entries.append(LogEntry(sequence: sequence, timestamp: timestamp, formattedTimestamp: formattedTimestamp,
                                            source: .supervised, message: line, targetID: descriptor.targetID,
                                            serviceLabel: descriptor.serviceLabel, serviceColorIndex: descriptor.colorIndex))
                    sequence &+= 1
                }
            }
            skip = 0
        }
        pending = []
        pendingCount = 0
        isAttaching = false
        pendingAttachTargetIDs.removeAll(keepingCapacity: false)
        publishSnapshot()
    }

    private func appendActiveSource(_ source: LogSourceKind, atStart: Bool = false) {
        guard !activeSources.contains(source) else { return }
        if atStart {
            activeSources.insert(source, at: 0)
        } else {
            activeSources.append(source)
        }
    }

    private func appendStatusMessage(_ message: String, descriptor: ProcessLogTargetDescriptor? = nil) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isAttaching = false
        pendingAttachTargetIDs.removeAll(keepingCapacity: false)
        let effectiveDescriptor = currentTargets.count > 1 ? descriptor : nil
        let formatted = effectiveDescriptor.map { "[\($0.serviceLabel)] \(trimmed)" } ?? trimmed
        guard !statusMessages.contains(formatted) else { return }
        statusMessages.append(formatted)
    }

    private func completeTargetAttach(_ targetID: String, token: UUID, publishIfUnchanged: Bool = false) {
        guard self.sessionToken == token else { return }
        let removed = pendingAttachTargetIDs.remove(targetID) != nil
        if pendingAttachTargetIDs.isEmpty && isAttaching {
            isAttaching = false
            publishSnapshot()
        } else if (removed || publishIfUnchanged) && publishIfUnchanged {
            publishSnapshot()
        }
    }

    private func matchSupervisedProcess(forPID pid: Int32, in processes: [SupervisedProcess]) -> SupervisedProcess? {
        if let exact = processes.first(where: { $0.pid == pid }) {
            return exact
        }
        let activeProcesses = processes.filter { $0.state == .running || $0.state == .starting }
        guard !activeProcesses.isEmpty else { return nil }

        var visited: Set<Int32> = [pid]
        var currentPID = pid
        for _ in 0..<16 {
            guard let info = portProbe.inspectProcess(pid: currentPID) else { break }
            if let matched = activeProcesses.first(where: { proc in
                proc.pid == info.pid || (info.pgid > 1 && proc.pgid == info.pgid)
            }) {
                return matched
            }
            let parentPID = info.ppid
            guard parentPID > 1, visited.insert(parentPID).inserted else { break }
            currentPID = parentPID
        }
        return nil
    }

    private static func defaultServiceLabel(for target: ConsoleTarget) -> String {
        switch target {
        case let .hostProcess(pid):
            return "PID \(pid)"
        case let .container(_, _, serviceName):
            return serviceName
        }
    }

    private func cancelActiveStreams() {
        flushTask?.cancel()
        flushTask = nil
        for task in activeTasks {
            task.cancel()
        }
        activeTasks.removeAll(keepingCapacity: false)
    }

    private func publishSnapshot() {
        revision &+= 1
        guard let onUpdateHandler else { return }
        #if CONSOLE_BENCHMARK
        ConsoleTrace.sample("Queued", entries.last?.sequence ?? 0, entries.count)
        #endif
        onUpdateHandler(currentSnapshot())
    }
}
