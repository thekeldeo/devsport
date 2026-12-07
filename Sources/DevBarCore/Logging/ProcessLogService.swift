import Foundation

public struct ProcessLogSessionSnapshot: Equatable, Sendable {
    public var target: ConsoleTarget?
    public var entries: [LogEntry]
    public var activeSources: [LogSourceKind]
    public var statusMessages: [String]
    public var streamInspection: ProcessLogDescriptorInspection?
    public var attachedTTYPath: String?
    public var isStreaming: Bool

    public init(
        target: ConsoleTarget? = nil,
        entries: [LogEntry] = [],
        activeSources: [LogSourceKind] = [],
        statusMessages: [String] = [],
        streamInspection: ProcessLogDescriptorInspection? = nil,
        attachedTTYPath: String? = nil,
        isStreaming: Bool = false
    ) {
        self.target = target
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
    public static let defaultFlushInterval: TimeInterval = 0.075

    private let portProbe: any PortProbing
    private let unifiedLogStreamer: any UnifiedLogStreaming
    private let fileTailer: any FileLogTailing
    private let dockerRunner: any DockerCLIRunning
    private let supervisor: ProcessSupervisor?
    public let maxEntries: Int
    public let flushInterval: TimeInterval

    private var onUpdateHandler: (@Sendable (ProcessLogSessionSnapshot) -> Void)?

    private var currentTarget: ConsoleTarget?
    private var sessionToken = UUID()
    private var nextSequence: UInt64 = 1

    private var entries: [LogEntry] = []
    private var pendingEntries: [LogEntry] = []
    private var activeSources: [LogSourceKind] = []
    private var statusMessages: [String] = []
    private var streamInspection: ProcessLogDescriptorInspection?
    private var attachedTTYPath: String?
    private var isStreaming: Bool = false

    private var trackedSupervisedID: String?
    private var trackedSupervisedTotalAppended: UInt64 = 0

    private var activeTasks: [Task<Void, Never>] = []
    private var flushTask: Task<Void, Never>?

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

    public func setOnUpdate(_ handler: (@Sendable (ProcessLogSessionSnapshot) -> Void)?) {
        self.onUpdateHandler = handler
    }

    public func currentSnapshot() -> ProcessLogSessionSnapshot {
        ProcessLogSessionSnapshot(
            target: currentTarget,
            entries: entries,
            activeSources: activeSources,
            statusMessages: statusMessages,
            streamInspection: streamInspection,
            attachedTTYPath: attachedTTYPath,
            isStreaming: isStreaming
        )
    }

    public func selectTarget(
        _ target: ConsoleTarget?,
        supervisedProcesses: [SupervisedProcess] = []
    ) async {
        cancelActiveStreams()
        sessionToken = UUID()
        let token = sessionToken

        currentTarget = target
        entries.removeAll(keepingCapacity: false)
        pendingEntries.removeAll(keepingCapacity: false)
        activeSources.removeAll(keepingCapacity: false)
        statusMessages.removeAll(keepingCapacity: false)
        streamInspection = nil
        attachedTTYPath = nil
        trackedSupervisedID = nil
        trackedSupervisedTotalAppended = 0

        guard let target else {
            isStreaming = false
            publishSnapshot()
            return
        }

        isStreaming = true
        publishSnapshot()

        switch target {
        case let .hostProcess(pid):
            await startHostProcessStreams(
                pid: pid,
                token: token,
                providedSupervised: supervisedProcesses
            )

        case let .container(containerID, projectName, serviceName):
            startDockerContainerStream(
                containerID: containerID,
                projectName: projectName,
                serviceName: serviceName,
                token: token
            )
        }
    }

    public func notifySupervisedProcesses(_ processes: [SupervisedProcess]) {
        guard case let .hostProcess(pid) = currentTarget else { return }

        let matched: SupervisedProcess?
        if let trackedID = trackedSupervisedID {
            matched = processes.first { $0.id == trackedID }
        } else {
            matched = processes.first { $0.pid == pid }
        }
        guard let proc = matched else { return }

        if trackedSupervisedID == nil {
            trackedSupervisedID = proc.id
            trackedSupervisedTotalAppended = proc.logBuffer.totalAppendedCount
            attachedTTYPath = nil
            if !activeSources.contains(.supervised) {
                activeSources.insert(.supervised, at: 0)
            }
            let seeded = proc.logLines.map { line in
                makeEntry(source: .supervised, severity: .default, message: line)
            }
            if !seeded.isEmpty {
                enqueueEntries(seeded, flushImmediately: true)
            } else {
                publishSnapshot()
            }
            return
        }

        let currentTotal = proc.logBuffer.totalAppendedCount
        if currentTotal > trackedSupervisedTotalAppended {
            let delta = Int(min(UInt64(proc.logLines.count), currentTotal - trackedSupervisedTotalAppended))
            trackedSupervisedTotalAppended = currentTotal
            if delta > 0 {
                let newLines = Array(proc.logLines.suffix(delta))
                let newEntries = newLines.map { line in
                    makeEntry(source: .supervised, severity: .default, message: line)
                }
                enqueueEntries(newEntries)
            }
        }
    }

    public func clearLogs() {
        entries.removeAll(keepingCapacity: false)
        pendingEntries.removeAll(keepingCapacity: false)
        publishSnapshot()
    }

    public func stop() {
        cancelActiveStreams()
        sessionToken = UUID()
        currentTarget = nil
        entries.removeAll(keepingCapacity: false)
        pendingEntries.removeAll(keepingCapacity: false)
        activeSources.removeAll(keepingCapacity: false)
        statusMessages.removeAll(keepingCapacity: false)
        streamInspection = nil
        attachedTTYPath = nil
        trackedSupervisedID = nil
        trackedSupervisedTotalAppended = 0
        isStreaming = false
        publishSnapshot()
    }

    // MARK: - Stream Setup

    private func startHostProcessStreams(
        pid: Int32,
        token: UUID,
        providedSupervised: [SupervisedProcess]
    ) async {
        let probe = self.portProbe
        let openFiles = await Task.detached(priority: .utility) {
            probe.inspectOpenFiles(pid: pid)
        }.value

        guard self.sessionToken == token, !Task.isCancelled else { return }

        let inspection = ProcessLogDescriptorInspection.inspect(openFiles: openFiles)
        self.streamInspection = inspection

        var matchedSupervised = providedSupervised.first { $0.pid == pid }
        if matchedSupervised == nil, let supervisor {
            let supervisorProcs = await supervisor.allSupervisedProcesses()
            guard self.sessionToken == token, !Task.isCancelled else { return }
            matchedSupervised = supervisorProcs.first { $0.pid == pid }
        }

        if let proc = matchedSupervised {
            trackedSupervisedID = proc.id
            trackedSupervisedTotalAppended = proc.logBuffer.totalAppendedCount
            attachedTTYPath = nil
            activeSources.append(.supervised)
            let seeded = proc.logLines.map { line in
                makeEntry(source: .supervised, severity: .default, message: line)
            }
            if !seeded.isEmpty {
                enqueueEntries(seeded, flushImmediately: true)
            }
        } else {
            attachedTTYPath = inspection.attachedTTYPath
        }

        for path in inspection.readableLogFilePaths {
            let source = LogSourceKind.file(path: path)
            activeSources.append(source)
            let tailer = self.fileTailer
            let task = Task { [weak self] in
                for await event in tailer.tailFile(path: path) {
                    if Task.isCancelled { break }
                    await self?.handleFileTailEvent(event, source: source, token: token)
                }
            }
            activeTasks.append(task)
        }

        activeSources.append(.unifiedLog)
        let streamer = self.unifiedLogStreamer
        let unifiedTask = Task { [weak self] in
            let recent = await streamer.fetchRecentEntries(pid: pid, lastWindow: "2m")
            if Task.isCancelled { return }
            await self?.handleUnifiedBackfill(recent.entries, statusNote: recent.statusNote, token: token)

            for await event in streamer.streamLiveEntries(pid: pid) {
                if Task.isCancelled { break }
                await self?.handleUnifiedLiveEvent(event, pid: pid, token: token)
            }
        }
        activeTasks.append(unifiedTask)

        publishSnapshot()
    }

    private func startDockerContainerStream(
        containerID: String,
        projectName: String,
        serviceName: String,
        token: UUID
    ) {
        activeSources.append(.docker)
        let runner = self.dockerRunner
        let task = Task { [weak self] in
            guard let dockerPath = runner.resolveDockerExecutable() else {
                await self?.handleDockerStatus(
                    "Docker CLI was not found on this Mac.",
                    finished: true,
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
                        token: token
                    )
                }
                if !Task.isCancelled {
                    await self?.handleDockerStatus(nil, finished: true, token: token)
                }
            } catch {
                if !Task.isCancelled {
                    await self?.handleDockerStatus(
                        "Container log stream unavailable: \(error.localizedDescription)",
                        finished: true,
                        token: token
                    )
                }
            }
        }
        activeTasks.append(task)
        publishSnapshot()
    }

    // MARK: - Event Handlers

    private func handleFileTailEvent(_ event: FileLogTailEvent, source: LogSourceKind, token: UUID) {
        guard self.sessionToken == token else { return }
        switch event {
        case let .lines(lines):
            let newEntries = lines.map { makeEntry(source: source, severity: .default, message: $0) }
            enqueueEntries(newEntries)
        case let .status(note):
            appendStatusMessage(note)
            publishSnapshot()
        }
    }

    private func handleUnifiedBackfill(
        _ payloads: [UnifiedLogEntryPayload],
        statusNote: String?,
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
                    message: payload.message
                )
            }
            enqueueEntries(mapped, flushImmediately: true)
        }
        if let statusNote, !statusNote.isEmpty {
            appendStatusMessage(statusNote)
            publishSnapshot()
        }
    }

    private func handleUnifiedLiveEvent(
        _ event: UnifiedLogStreamEvent,
        pid: Int32,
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
                message: payload.message
            )
            enqueueEntries([entry])
        case let .status(note):
            appendStatusMessage(note)
            publishSnapshot()
        }
    }

    private func handleDockerLine(
        _ line: String,
        projectName: String,
        serviceName: String,
        token: UUID
    ) {
        guard self.sessionToken == token else { return }
        let entry = makeEntry(
            source: .docker,
            severity: .default,
            subsystem: projectName,
            category: serviceName,
            message: line
        )
        enqueueEntries([entry])
    }

    private func handleDockerStatus(_ message: String?, finished: Bool, token: UUID) {
        guard self.sessionToken == token else { return }
        if let message, !message.isEmpty {
            appendStatusMessage(message)
        }
        if finished {
            flushPendingEntries(forcePublish: true)
            isStreaming = false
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
        message: String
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
            message: message
        )
    }

    private func enqueueEntries(_ newEntries: [LogEntry], flushImmediately: Bool = false) {
        guard !newEntries.isEmpty else { return }
        pendingEntries.append(contentsOf: newEntries)

        if flushImmediately || pendingEntries.count >= 200 {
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
        flushTask = nil
        guard self.sessionToken == token else { return }
        flushPendingEntries(forcePublish: true)
    }

    private func flushPendingEntries(forcePublish: Bool) {
        guard !pendingEntries.isEmpty else {
            if forcePublish { publishSnapshot() }
            return
        }
        entries.append(contentsOf: pendingEntries)
        pendingEntries.removeAll(keepingCapacity: true)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        publishSnapshot()
    }

    private func appendStatusMessage(_ message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !statusMessages.contains(trimmed) else { return }
        statusMessages.append(trimmed)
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
