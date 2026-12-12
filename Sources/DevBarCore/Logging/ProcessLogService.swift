import Foundation

public struct ProcessLogSessionSnapshot: Equatable, Sendable {
    // Identifies the selection even when reopening the same PID.
    var requestID: UUID?
    public var target: ConsoleTarget?
    public var targets: [ProcessLogTargetDescriptor]
    public var entries: [LogEntry]
    public var activeSources: [LogSourceKind]
    public var statusMessages: [String]
    public var streamInspection: ProcessLogDescriptorInspection?
    public var attachedTTYPath: String?
    public var isStreaming: Bool

    public init(
        target: ConsoleTarget? = nil,
        targets: [ProcessLogTargetDescriptor] = [],
        entries: [LogEntry] = [],
        activeSources: [LogSourceKind] = [],
        statusMessages: [String] = [],
        streamInspection: ProcessLogDescriptorInspection? = nil,
        attachedTTYPath: String? = nil,
        isStreaming: Bool = false
    ) {
        self.target = target
        self.targets = targets
        self.entries = entries
        self.activeSources = activeSources
        self.statusMessages = statusMessages
        self.streamInspection = streamInspection
        self.attachedTTYPath = attachedTTYPath
        self.isStreaming = isStreaming
    }
}

public actor ProcessLogService {
    public static let defaultMaxEntries = 5_000
    public static let multiTargetMaxEntries = 10_000
    public static let defaultFlushInterval: TimeInterval = 0.1

    private let portProbe: any PortProbing
    private let unifiedLogStreamer: any UnifiedLogStreaming
    private let fileTailer: any FileLogTailing
    private let dockerRunner: any DockerCLIRunning
    private let supervisor: ProcessSupervisor?
    public let maxEntries: Int
    public let flushInterval: TimeInterval

    private var onUpdateHandler: (@Sendable (ProcessLogSessionSnapshot) -> Void)?

    private var currentTarget: ConsoleTarget?
    private var currentTargets: [ProcessLogTargetDescriptor] = []
    private var sessionToken = UUID()
    private var requestID: UUID?
    private var nextSequence: UInt64 = 1

    private var entries: [LogEntry] = []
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
    private var activeSources: [LogSourceKind] = []
    private var statusMessages: [String] = []
    private var streamInspection: ProcessLogDescriptorInspection?
    private var attachedTTYPath: String?
    private var isStreaming: Bool = false

    private var trackedSupervisedByTargetID: [String: (supervisedID: String, totalAppended: UInt64)] = [:]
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
        flushInterval: TimeInterval = ProcessLogService.defaultFlushInterval
    ) {
        self.portProbe = portProbe
        self.unifiedLogStreamer = unifiedLogStreamer
        self.fileTailer = fileTailer
        self.dockerRunner = dockerRunner
        self.supervisor = supervisor
        self.maxEntries = max(1, maxEntries)
        self.flushInterval = max(0.005, flushInterval)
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
            entries: entries,
            activeSources: activeSources,
            statusMessages: statusMessages,
            streamInspection: streamInspection,
            attachedTTYPath: attachedTTYPath,
            isStreaming: isStreaming
        )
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
        cancelActiveStreams()
        sessionToken = UUID()
        let token = sessionToken

        let targets = targets.map { original in
            var descriptor = original
            if case let .hostProcess(pid) = original.target, !original.stdoutOnly {
                let command = matchSupervisedProcess(forPID: pid, in: supervisedProcesses)?.command
                if ProcessTreeResolver.usesNodeStdout(command) {
                    descriptor.stdoutOnly = true
                } else if let info = portProbe.inspectProcess(pid: pid) {
                    descriptor.stdoutOnly = [info.name, info.executablePath, info.commandLine]
                        .contains(where: ProcessTreeResolver.usesNodeStdout)
                }
            }
            return descriptor
        }
        currentTargets = targets
        currentTarget = targets.count == 1 ? targets.first?.target : nil
        entries.removeAll(keepingCapacity: false)
        pending = []
        pendingCount = 0
        activeSources.removeAll(keepingCapacity: false)
        statusMessages.removeAll(keepingCapacity: false)
        streamInspection = nil
        attachedTTYPath = nil
        trackedSupervisedByTargetID.removeAll(keepingCapacity: false)
        activeDockerTargetIDs.removeAll(keepingCapacity: false)
        hasHostStreamTargets = false

        let hasLiveTargets = targets.contains { $0.target != nil }
        guard !targets.isEmpty || !retainedEntries.isEmpty else {
            isStreaming = false
            publishSnapshot()
            return
        }

        isStreaming = hasLiveTargets

        if !retainedEntries.isEmpty {
            let strictIDs = Set(targets.filter(\.stdoutOnly).map(\.targetID))
            let mappedRetained = retainedEntries.compactMap { entry -> LogEntry? in
                if entry.source != .supervised,
                   entry.targetID.map(strictIDs.contains) ?? !strictIDs.isEmpty { return nil }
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
            enqueueEntries(mappedRetained, flushImmediately: true)
        } else {
            publishSnapshot()
        }

        let isSingleTarget = targets.count == 1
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
                isSingleTarget: isSingleTarget
            )
        } else if hostDescriptors.count > 1 {
            await withTaskGroup(of: Void.self) { group in
                for item in hostDescriptors {
                    group.addTask {
                        await self.startHostProcessStreams(
                            pid: item.pid,
                            descriptor: item.descriptor,
                            token: token,
                            providedSupervised: supervisedProcesses,
                            isSingleTarget: false
                        )
                    }
                }
            }
        }
    }

    /// Apply each completed chunk once, even when it overlaps an initial seed
    /// or a later lifecycle snapshot from the supervisor.
    func appendSupervisedOutput(id: String, lines: [String], total: UInt64) {
        for descriptor in currentTargets {
            guard let tracked = trackedSupervisedByTargetID[descriptor.targetID],
                  tracked.supervisedID == id, total > tracked.totalAppended else { continue }
            let count = min(UInt64(lines.count), total - tracked.totalAppended)
            trackedSupervisedByTargetID[descriptor.targetID] = (id, total)
            guard count > 0 else { continue }
            let first = nextSequence
            nextSequence &+= count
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
                matched = processes.first { $0.id == tracked.supervisedID }
            } else {
                matched = matchSupervisedProcess(forPID: pid, in: processes)
            }
            guard let proc = matched else { continue }

            if tracked == nil {
                guard !descriptor.stdoutOnly || ProcessTreeResolver.usesNodeStdout(proc.command) else { continue }
                trackedSupervisedByTargetID[descriptor.targetID] = (
                    supervisedID: proc.id,
                    totalAppended: proc.logBuffer.totalAppendedCount
                )
                if currentTargets.count == 1 {
                    attachedTTYPath = nil
                }
                appendActiveSource(.supervised, atStart: true)
                let seeded = proc.logLines.map { line in
                    makeEntry(
                        source: .supervised,
                        severity: .default,
                        message: line,
                        descriptor: descriptor
                    )
                }
                if !seeded.isEmpty {
                    enqueueEntries(seeded, flushImmediately: true)
                } else {
                    publishSnapshot()
                }
                continue
            }

            guard let currentTracked = trackedSupervisedByTargetID[descriptor.targetID] else { continue }
            let currentTotal = proc.logBuffer.totalAppendedCount
            if currentTotal > currentTracked.totalAppended {
                let delta = Int(min(UInt64(proc.logLines.count), currentTotal - currentTracked.totalAppended))
                trackedSupervisedByTargetID[descriptor.targetID] = (
                    supervisedID: currentTracked.supervisedID,
                    totalAppended: currentTotal
                )
                if delta > 0 {
                    let newLines = Array(proc.logLines.suffix(delta))
                    let newEntries = newLines.map { line in
                        makeEntry(
                            source: .supervised,
                            severity: .default,
                            message: line,
                            descriptor: descriptor
                        )
                    }
                    enqueueEntries(newEntries)
                }
            }
        }
    }

    public func clearLogs() {
        entries.removeAll(keepingCapacity: false)
        pending = []
        pendingCount = 0
        publishSnapshot()
    }

    public func stop() {
        requestID = nil
        cancelActiveStreams()
        sessionToken = UUID()
        currentTarget = nil
        currentTargets.removeAll(keepingCapacity: false)
        entries.removeAll(keepingCapacity: false)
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
        publishSnapshot()
    }

    // MARK: - Stream Setup

    private func startHostProcessStreams(
        pid: Int32,
        descriptor: ProcessLogTargetDescriptor,
        token: UUID,
        providedSupervised: [SupervisedProcess],
        isSingleTarget: Bool
    ) async {
        let probe = self.portProbe
        let openFiles = await Task.detached(priority: .utility) {
            probe.inspectOpenFiles(pid: pid)
        }.value

        guard self.sessionToken == token, !Task.isCancelled else { return }

        let inspection = ProcessLogDescriptorInspection.inspect(openFiles: openFiles)
        if isSingleTarget {
            self.streamInspection = inspection
        }

        var matchedSupervised = matchSupervisedProcess(forPID: pid, in: providedSupervised)
        if let supervisor {
            let supervisorProcs = await supervisor.allSupervisedProcesses()
            guard self.sessionToken == token, !Task.isCancelled else { return }
            matchedSupervised = matchSupervisedProcess(forPID: pid, in: supervisorProcs) ?? matchedSupervised
        }

        var resolvedDescriptor = descriptor
        if let proc = matchedSupervised {
            if ProcessTreeResolver.usesNodeStdout(proc.command) {
                resolvedDescriptor.stdoutOnly = true
                if let index = currentTargets.firstIndex(where: { $0.id == resolvedDescriptor.id }) {
                    currentTargets[index] = resolvedDescriptor
                }
            } else if resolvedDescriptor.stdoutOnly {
                // An arbitrary ancestor may already have merged stdout and stderr.
                matchedSupervised = nil
            }
        }
        let descriptor = resolvedDescriptor

        if let proc = matchedSupervised, trackedSupervisedByTargetID[descriptor.targetID] == nil {
            trackedSupervisedByTargetID[descriptor.targetID] = (
                supervisedID: proc.id,
                totalAppended: proc.logBuffer.totalAppendedCount
            )
            if isSingleTarget {
                attachedTTYPath = nil
            }
            appendActiveSource(.supervised)
            let seeded = proc.logLines.map { line in
                makeEntry(
                    source: .supervised,
                    severity: .default,
                    message: line,
                    descriptor: descriptor
                )
            }
            if !seeded.isEmpty {
                enqueueEntries(seeded, flushImmediately: true)
                if descriptor.stdoutOnly { return }
            }
        } else if isSingleTarget && trackedSupervisedByTargetID[descriptor.targetID] == nil {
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
                appendStatusMessage("Stdout unavailable. Launch this command under DevBar supervision to capture it.",
                                    descriptor: isSingleTarget ? nil : descriptor)
            }
        }
        for path in paths {
            let source = LogSourceKind.file(path: path)
            appendActiveSource(source)
            let tailer = self.fileTailer
            let task = Task { [weak self] in
                for await event in tailer.tailFile(path: path) {
                    if Task.isCancelled { break }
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
        guard !descriptor.stdoutOnly && (includeUnifiedLog || !hasDirectProcessSource) else {
            publishSnapshot()
            return
        }
        appendActiveSource(.unifiedLog)
        let streamer = self.unifiedLogStreamer
        let unifiedTask = Task { [weak self] in
            let recent = await streamer.fetchRecentEntries(pid: pid, lastWindow: "2m")
            if Task.isCancelled { return }
            await self?.handleUnifiedBackfill(
                recent.entries,
                statusNote: recent.statusNote,
                descriptor: descriptor,
                isSingleTarget: isSingleTarget,
                token: token
            )

            for await event in streamer.streamLiveEntries(pid: pid) {
                if Task.isCancelled { break }
                await self?.handleUnifiedLiveEvent(
                    event,
                    pid: pid,
                    descriptor: descriptor,
                    isSingleTarget: isSingleTarget,
                    token: token
                )
            }
        }
        activeTasks.append(unifiedTask)

        publishSnapshot()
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

            let stream = runner.streamLogs(
                executable: dockerPath,
                arguments: ["logs", "--tail", "400", "-f", containerID]
            )
            do {
                for try await line in stream {
                    if Task.isCancelled { break }
                    await self?.handleDockerLine(
                        line,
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

    private func handleUnifiedLiveEvent(
        _ event: UnifiedLogStreamEvent,
        pid: Int32,
        descriptor: ProcessLogTargetDescriptor,
        isSingleTarget: Bool,
        token: UUID
    ) {
        guard self.sessionToken == token else { return }
        switch event {
        case let .entry(payload):
            let emptyNote = "No recent Unified Log entries recorded for PID \(pid)."
            statusMessages.removeAll { $0 == emptyNote }
            let entry = makeEntry(
                timestamp: payload.timestamp,
                source: .unifiedLog,
                severity: payload.severity,
                subsystem: payload.subsystem,
                category: payload.category,
                message: payload.message,
                descriptor: descriptor
            )
            enqueueEntries([entry])
        case let .status(note):
            appendStatusMessage(note, descriptor: isSingleTarget ? nil : descriptor)
            publishSnapshot()
        }
    }

    private func handleDockerLine(
        _ line: String,
        projectName: String,
        serviceName: String,
        descriptor: ProcessLogTargetDescriptor,
        token: UUID
    ) {
        guard self.sessionToken == token else { return }
        let entry = makeEntry(
            source: .docker,
            severity: .default,
            subsystem: projectName,
            category: serviceName,
            message: line,
            descriptor: descriptor
        )
        enqueueEntries([entry])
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
            flushPendingEntries(forcePublish: true)
            if activeDockerTargetIDs.isEmpty && !hasHostStreamTargets {
                isStreaming = false
            }
        }
        publishSnapshot()
    }

    // MARK: - Ring Buffer & Batching

    private func makeEntry(
        timestamp: Date = Date(),
        source: LogSourceKind,
        severity: LogSeverity,
        subsystem: String? = nil,
        category: String? = nil,
        message: String,
        descriptor: ProcessLogTargetDescriptor
    ) -> LogEntry {
        makeEntry(
            timestamp: timestamp,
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
        var result = Array(entries.suffix(keep))
        result.reserveCapacity(min(cap, result.count + pendingCount))
        var skip = max(0, pendingCount - cap)
        for batch in pending {
            switch batch {
            case .ready(let prepared):
                result.append(contentsOf: prepared.dropFirst(skip))
            case let .output(lines, descriptor, timestamp, first):
                var sequence = first &+ UInt64(skip)
                for line in lines.dropFirst(skip) {
                    result.append(LogEntry(sequence: sequence, timestamp: timestamp, source: .supervised,
                                           message: line, targetID: descriptor.targetID,
                                           serviceLabel: descriptor.serviceLabel, serviceColorIndex: descriptor.colorIndex))
                    sequence &+= 1
                }
            }
            skip = 0
        }
        entries = result
        pending = []
        pendingCount = 0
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
        let effectiveDescriptor = currentTargets.count > 1 ? descriptor : nil
        let formatted = effectiveDescriptor.map { "[\($0.serviceLabel)] \(trimmed)" } ?? trimmed
        guard !statusMessages.contains(formatted) else { return }
        statusMessages.append(formatted)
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
        guard let onUpdateHandler else { return }
        onUpdateHandler(currentSnapshot())
    }
}
