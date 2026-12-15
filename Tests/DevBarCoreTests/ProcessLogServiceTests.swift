import os
import Foundation
import Testing
@testable import DevBarCore

private struct StubLogPortProbe: PortProbing {
    var openFilesByPID: [Int32: [ProcessOpenFile]]

    func scanListeners() -> [RawPortSample] { [] }
    func inspectProcess(pid: Int32) -> RawProcessInfo? { nil }
    func inspectOpenFiles(pid: Int32) -> [ProcessOpenFile] {
        openFilesByPID[pid] ?? []
    }
}

private final class MockUnifiedLogStreamer: UnifiedLogStreaming, @unchecked Sendable {
    private let lock = NSLock()
    var recentByPID: [Int32: ([UnifiedLogEntryPayload], String?)] = [:]
    var continuationsByPID: [Int32: AsyncStream<UnifiedLogStreamEvent>.Continuation] = [:]
    var cancelledPIDs: [Int32] = []

    func fetchRecentEntries(pid: Int32, lastWindow: String) async -> (entries: [UnifiedLogEntryPayload], statusNote: String?) {
        lock.withLock { recentByPID[pid] ?? ([], nil) }
    }

    func streamLiveEntries(pid: Int32) -> AsyncStream<UnifiedLogStreamEvent> {
        AsyncStream { continuation in
            self.lock.lock()
            self.continuationsByPID[pid] = continuation
            self.lock.unlock()

            continuation.onTermination = { _ in
                self.lock.lock()
                self.cancelledPIDs.append(pid)
                self.continuationsByPID.removeValue(forKey: pid)
                self.lock.unlock()
            }
        }
    }

    func hasContinuation(forPID pid: Int32) -> Bool {
        lock.withLock { continuationsByPID[pid] != nil }
    }

    func emit(_ event: UnifiedLogStreamEvent, forPID pid: Int32) {
        let cont = lock.withLock { continuationsByPID[pid] }
        cont?.yield(event)
    }
}

private final class MockDockerStreamRunner: DockerCLIRunning, @unchecked Sendable {
    private let lock = NSLock()
    var executable: String? = "/opt/homebrew/bin/docker"
    var lines: [String] = []

    func resolveDockerExecutable() -> String? {
        lock.withLock { executable }
    }

    func runCommand(executable: String, arguments: [String], currentDirectory: String?) async throws -> DockerCommandResult {
        DockerCommandResult(exitCode: 0)
    }

    func streamEvents(executable: String, arguments: [String]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func streamLogs(executable: String, arguments: [String]) -> AsyncThrowingStream<String, Error> {
        let snapshotLines = lock.withLock { lines }
        return AsyncThrowingStream { continuation in
            for line in snapshotLines {
                continuation.yield(line)
            }
            continuation.finish()
        }
    }
}

private actor SnapshotCollector {
    private(set) var latest: ProcessLogSessionSnapshot = ProcessLogSessionSnapshot()

    func update(_ snapshot: ProcessLogSessionSnapshot) {
        latest = snapshot
    }
}

@Test func processLogServiceAggregatesMultiSourceStreamsAndDetectsExternalTTYAndCancelsOnSwitch() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-log-svc-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let diskLog = tempDir.appendingPathComponent("app.log")
    try "file-line-1\n".write(to: diskLog, atomically: true, encoding: .utf8)

    let probe = StubLogPortProbe(openFilesByPID: [
        101: [
            ProcessOpenFile(fd: 1, kind: .characterDevice, path: "/dev/ttys004"),
            ProcessOpenFile(fd: 2, kind: .characterDevice, path: "/dev/ttys004"),
            ProcessOpenFile(fd: 4, kind: .regularFile, path: diskLog.path)
        ],
        202: [
            ProcessOpenFile(fd: 1, kind: .pipe, path: ""),
            ProcessOpenFile(fd: 2, kind: .pipe, path: "")
        ]
    ])

    let unified = MockUnifiedLogStreamer()
    unified.recentByPID[101] = (
        [
            UnifiedLogEntryPayload(
                timestamp: Date(timeIntervalSince1970: 1_700_000_000),
                severity: .info,
                subsystem: "com.test.app",
                category: "boot",
                message: "unified-backfill-1"
            )
        ],
        nil
    )
    unified.recentByPID[202] = ([], "No recent Unified Log entries recorded for PID 202.")

    let dockerRunner = MockDockerStreamRunner()
    dockerRunner.lines = ["\u{001B}[32mdocker-ready\u{001B}[0m"]

    let service = ProcessLogService(
        portProbe: probe,
        unifiedLogStreamer: unified,
        fileTailer: DiskFileLogTailer(pollInterval: 0.03),
        dockerRunner: dockerRunner,
        flushInterval: 0.01
    )

    let collector = SnapshotCollector()
    await service.setOnUpdate { snapshot in
        Task { await collector.update(snapshot) }
    }

    // 1. Select unsupervised host PID 101 with /dev/ttys004 + disk log + unified log
    await service.selectTarget(.hostProcess(pid: 101))
    for _ in 0..<40 {
        if unified.hasContinuation(forPID: 101) { break }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    unified.emit(
        .entry(UnifiedLogEntryPayload(timestamp: Date(), severity: .error, message: "unified-live-err")),
        forPID: 101
    )

    for _ in 0..<40 {
        let snap = await collector.latest
        let msgs = snap.entries.map(\.message)
        if msgs.contains("file-line-1") && msgs.contains("unified-backfill-1") && msgs.contains("unified-live-err") {
            break
        }
        try await Task.sleep(nanoseconds: 25_000_000)
    }

    let snap101 = await collector.latest
    #expect(snap101.attachedTTYPath == "/dev/ttys004")
    #expect(snap101.activeSources.contains(.unifiedLog))
    #expect(snap101.activeSources.contains(.file(path: diskLog.path)))
    #expect(snap101.entries.map(\.message).contains("file-line-1"))
    #expect(snap101.entries.map(\.message).contains("unified-backfill-1"))
    #expect(snap101.entries.map(\.message).contains("unified-live-err"))

    // 2. Switch to supervised PID 202 -> cancels PID 101 unified stream and streams supervised buffer
    var ring = LogRingBuffer(capacity: SupervisedProcess.defaultLogCapacity)
    ring.append("\u{001B}[36msup-line-1\u{001B}[0m")
    let supervisedProc = SupervisedProcess(
        port: 3000,
        workspacePath: tempDir.path,
        command: "pnpm dev",
        pid: 202,
        pgid: 202,
        state: .running,
        logBuffer: ring
    )
    await service.selectTarget(.hostProcess(pid: 202), supervisedProcesses: [supervisedProc])

    // Emitting a late event to PID 101 must NOT pollute PID 202
    unified.emit(
        .entry(UnifiedLogEntryPayload(timestamp: Date(), severity: .fault, message: "stale-101")),
        forPID: 101
    )

    // Notify incremental supervised output
    var updatedRing = ring
    updatedRing.append("sup-line-2")
    var updatedProc = supervisedProc
    updatedProc.logBuffer = updatedRing
    await service.notifySupervisedProcesses([updatedProc])

    for _ in 0..<40 {
        let snap = await collector.latest
        if snap.entries.map(\.message).contains("sup-line-2") { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }

    let snap202 = await collector.latest
    #expect(snap202.attachedTTYPath == nil)
    #expect(snap202.activeSources.contains(.supervised))
    #expect(snap202.entries.map(\.message).contains("sup-line-1"))
    #expect(snap202.entries.map(\.message).contains("sup-line-2"))
    #expect(!snap202.entries.map(\.message).contains("stale-101"))
    #expect(unified.cancelledPIDs.contains(101))

    // 3. Clear logs clears buffer while keeping target active
    await service.clearLogs()
    for _ in 0..<20 {
        if await collector.latest.entries.isEmpty { break }
        try await Task.sleep(nanoseconds: 15_000_000)
    }
    #expect(await collector.latest.entries.isEmpty)

    // 4. Switch to Docker container target
    await service.selectTarget(.container(containerID: "c-db", projectName: "app", serviceName: "db"))
    for _ in 0..<40 {
        let snap = await collector.latest
        if snap.entries.map(\.message).contains("docker-ready") { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }
    let snapDocker = await collector.latest
    #expect(snapDocker.activeSources == [.docker])
    #expect(snapDocker.entries.first?.message == "docker-ready")
    #expect(snapDocker.entries.first?.subsystem == "app")
    #expect(snapDocker.entries.first?.category == "db")

    await service.stop()
}

@Test func processLogServiceEnforcesBounded5000EntryRingBuffer() async throws {
    let probe = StubLogPortProbe(openFilesByPID: [:])
    let unified = MockUnifiedLogStreamer()
    let entries = (1...5_400).map { idx in
        UnifiedLogEntryPayload(
            timestamp: Date(),
            severity: .info,
            message: "msg-\(idx)"
        )
    }
    unified.recentByPID[303] = (entries, nil)

    let service = ProcessLogService(
        portProbe: probe,
        unifiedLogStreamer: unified,
        fileTailer: DiskFileLogTailer(),
        dockerRunner: MockDockerStreamRunner(),
        flushInterval: 0.01
    )

    let collector = SnapshotCollector()
    await service.setOnUpdate { snap in
        Task { await collector.update(snap) }
    }

    await service.selectTarget(.hostProcess(pid: 303))

    for _ in 0..<40 {
        if await collector.latest.entries.count == 5_000 { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }

    let snap = await collector.latest
    #expect(ProcessLogService.defaultMaxEntries == 5_000)
    #expect(snap.entries.count == 5_000)
    #expect(snap.entries.first?.message == "msg-401")
    #expect(snap.entries.last?.message == "msg-5400")

    await service.stop()
}

@Test func processLogServiceStreamsMultiTargetInterleavedLogsRetainedEntriesAndCancelsCleanly() async throws {
    let probe = StubLogPortProbe(openFilesByPID: [:])
    let unified = MockUnifiedLogStreamer()
    unified.recentByPID[401] = (
        [
            UnifiedLogEntryPayload(timestamp: Date(), severity: .info, message: "api-backfill")
        ],
        nil
    )
    unified.recentByPID[402] = ([], nil)

    let dockerRunner = MockDockerStreamRunner()
    dockerRunner.lines = ["db-ready"]

    let service = ProcessLogService(
        portProbe: probe,
        unifiedLogStreamer: unified,
        fileTailer: DiskFileLogTailer(),
        dockerRunner: dockerRunner,
        flushInterval: 0.01
    )

    let collector = SnapshotCollector()
    await service.setOnUpdate { snap in
        Task { await collector.update(snap) }
    }

    var supRing = LogRingBuffer(capacity: SupervisedProcess.defaultLogCapacity)
    supRing.append("worker-sup-1")
    let supProc = SupervisedProcess(
        port: 4002,
        workspacePath: "/tmp/worker",
        command: "node worker.js",
        pid: 402,
        pgid: 402,
        state: .running,
        logBuffer: supRing
    )

    let targetAPI = ProcessLogTargetDescriptor(
        target: .hostProcess(pid: 401),
        targetID: "pid:401",
        serviceLabel: "api",
        colorIndex: 0
    )
    let targetWorker = ProcessLogTargetDescriptor(
        target: .hostProcess(pid: 402),
        targetID: "pid:402",
        serviceLabel: "worker",
        colorIndex: 1
    )
    let targetDB = ProcessLogTargetDescriptor(
        target: .container(containerID: "c-pg", projectName: "stack", serviceName: "postgres"),
        targetID: "container:c-pg",
        serviceLabel: "postgres",
        colorIndex: 2
    )
    let targetStopped = ProcessLogTargetDescriptor(
        target: nil,
        targetID: "saved:stopped",
        serviceLabel: "migrator",
        colorIndex: 3
    )

    let retained = [
        LogEntry(
            sequence: 0,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            source: .supervised,
            severity: .default,
            message: "migrator-retained-1",
            targetID: "saved:stopped",
            serviceLabel: "migrator",
            serviceColorIndex: 3
        )
    ]

    await service.selectTargets(
        [targetAPI, targetWorker, targetDB, targetStopped],
        supervisedProcesses: [supProc],
        retainedEntries: retained
    )

    for _ in 0..<40 {
        if unified.hasContinuation(forPID: 401) { break }
        try await Task.sleep(nanoseconds: 10_000_000)
    }

    unified.emit(
        .entry(UnifiedLogEntryPayload(timestamp: Date(), severity: .error, message: "api-live-err")),
        forPID: 401
    )

    var updatedRing = supRing
    updatedRing.append("worker-sup-2")
    var updatedSup = supProc
    updatedSup.logBuffer = updatedRing
    await service.notifySupervisedProcesses([updatedSup])

    for _ in 0..<50 {
        let snap = await collector.latest
        let msgs = snap.entries.map(\.message)
        if msgs.contains("api-backfill")
            && msgs.contains("api-live-err")
            && msgs.contains("worker-sup-1")
            && msgs.contains("worker-sup-2")
            && msgs.contains("db-ready")
            && msgs.contains("migrator-retained-1") {
            break
        }
        try await Task.sleep(nanoseconds: 25_000_000)
    }

    let snap = await collector.latest
    #expect(snap.target == nil)
    #expect(snap.targets.count == 4)
    #expect(snap.isStreaming)
    #expect(snap.entries.first { $0.message == "api-live-err" }?.targetID == "pid:401")
    #expect(snap.entries.first { $0.message == "api-live-err" }?.serviceLabel == "api")
    #expect(snap.entries.first { $0.message == "api-live-err" }?.serviceColorIndex == 0)
    #expect(snap.entries.first { $0.message == "worker-sup-2" }?.targetID == "pid:402")
    #expect(snap.entries.first { $0.message == "worker-sup-2" }?.serviceColorIndex == 1)
    #expect(snap.entries.first { $0.message == "db-ready" }?.targetID == "container:c-pg")
    #expect(snap.entries.first { $0.message == "db-ready" }?.serviceColorIndex == 2)
    #expect(snap.entries.first { $0.message == "migrator-retained-1" }?.targetID == "saved:stopped")
    #expect(snap.entries.first { $0.message == "migrator-retained-1" }?.serviceColorIndex == 3)

    #expect(!unified.hasContinuation(forPID: 402))
    // Switch targets -> previous streams cancel cleanly and stale events are ignored
    await service.selectTargets([])
    unified.emit(
        .entry(UnifiedLogEntryPayload(timestamp: Date(), severity: .fault, message: "stale-after-clear")),
        forPID: 401
    )
    try await Task.sleep(nanoseconds: 30_000_000)

    let clearedSnap = await collector.latest
    #expect(clearedSnap.entries.isEmpty)
    #expect(!clearedSnap.isStreaming)
    #expect(unified.cancelledPIDs.contains(401))
    #expect(!unified.cancelledPIDs.contains(402))

    await service.stop()
}

@Test func processLogServiceEnforces10000CapInMultiTargetMode() async throws {
    let probe = StubLogPortProbe(openFilesByPID: [:])
    let unified = MockUnifiedLogStreamer()
    let batchA = (1...6_000).map { idx in
        UnifiedLogEntryPayload(timestamp: Date(), severity: .info, message: "a-\(idx)")
    }
    let batchB = (1...6_000).map { idx in
        UnifiedLogEntryPayload(timestamp: Date(), severity: .info, message: "b-\(idx)")
    }
    unified.recentByPID[501] = (batchA, nil)
    unified.recentByPID[502] = (batchB, nil)

    let service = ProcessLogService(
        portProbe: probe,
        unifiedLogStreamer: unified,
        fileTailer: DiskFileLogTailer(),
        dockerRunner: MockDockerStreamRunner(),
        flushInterval: 0.01
    )

    let collector = SnapshotCollector()
    await service.setOnUpdate { snap in
        Task { await collector.update(snap) }
    }

    await service.selectTargets([
        ProcessLogTargetDescriptor(target: .hostProcess(pid: 501), serviceLabel: "svc-a", colorIndex: 0),
        ProcessLogTargetDescriptor(target: .hostProcess(pid: 502), serviceLabel: "svc-b", colorIndex: 1)
    ])

    for _ in 0..<50 {
        if await collector.latest.entries.count == 10_000 { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }

    let snap = await collector.latest
    #expect(ProcessLogService.multiTargetMaxEntries == 10_000)
    #expect(snap.entries.count == 10_000)

    await service.stop()
}

private struct StubProcessTreePortProbe: PortProbing {
    var openFilesByPID: [Int32: [ProcessOpenFile]] = [:]
    var processInfoByPID: [Int32: RawProcessInfo] = [:]

    func scanListeners() -> [RawPortSample] { [] }
    func inspectProcess(pid: Int32) -> RawProcessInfo? { processInfoByPID[pid] }
    func inspectOpenFiles(pid: Int32) -> [ProcessOpenFile] { openFilesByPID[pid] ?? [] }
}

@Test func processLogServiceSkipsUnifiedLogWhenDirectSourceExistsAndFallsBackForExternalProcess() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-log-fallback-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let diskLog = tempDir.appendingPathComponent("node.log")
    try "node-file-line\n".write(to: diskLog, atomically: true, encoding: .utf8)

    let probe = StubLogPortProbe(openFilesByPID: [
        701: [
            ProcessOpenFile(fd: 1, kind: .characterDevice, path: "/dev/ttys009"),
            ProcessOpenFile(fd: 4, kind: .regularFile, path: diskLog.path)
        ],
        702: [
            ProcessOpenFile(fd: 1, kind: .characterDevice, path: "/dev/ttys010")
        ]
    ])

    let unified = MockUnifiedLogStreamer()
    unified.recentByPID[701] = ([UnifiedLogEntryPayload(timestamp: Date(), severity: .info, message: "unified-701")], nil)
    unified.recentByPID[702] = ([UnifiedLogEntryPayload(timestamp: Date(), severity: .info, message: "unified-702")], nil)

    let service = ProcessLogService(
        portProbe: probe,
        unifiedLogStreamer: unified,
        fileTailer: DiskFileLogTailer(pollInterval: 0.02),
        dockerRunner: MockDockerStreamRunner(),
        flushInterval: 0.01
    )
    await service.setIncludeUnifiedLog(false)

    let collector = SnapshotCollector()
    await service.setOnUpdate { snap in
        Task { await collector.update(snap) }
    }

    // 1. Direct file source exists -> unified log is skipped
    await service.selectTarget(.hostProcess(pid: 701))
    for _ in 0..<40 {
        let snap = await collector.latest
        if snap.entries.contains(where: { $0.message == "node-file-line" }) { break }
        try await Task.sleep(nanoseconds: 15_000_000)
    }
    let snap701 = await collector.latest
    #expect(!snap701.activeSources.contains(.unifiedLog))
    #expect(!unified.hasContinuation(forPID: 701))
    #expect(snap701.entries.contains(where: { $0.message == "node-file-line" }))

    // 2. External process with no direct source -> unified log starts as fallback
    await service.selectTarget(.hostProcess(pid: 702))
    for _ in 0..<40 {
        let snap = await collector.latest
        if snap.entries.contains(where: { $0.message == "unified-702" }) { break }
        try await Task.sleep(nanoseconds: 15_000_000)
    }
    let snap702 = await collector.latest
    #expect(snap702.activeSources.contains(.unifiedLog))
    #expect(snap702.entries.contains(where: { $0.message == "unified-702" }))

    await service.stop()
}

@Test func processLogServiceMatchesSupervisedDescendantWithDifferentPGIDViaParentChain() async throws {
    let supervised = SupervisedProcess(
        id: "sup-npm",
        port: 3000,
        workspacePath: "/tmp/app",
        command: "npm run dev",
        pid: 800,
        pgid: 800,
        state: .running,
        startedAt: Date(),
        logBuffer: {
            var buf = LogRingBuffer(capacity: 50)
            buf.append("vite ready on http://localhost:3000")
            return buf
        }()
    )

    // Child node process 802 spawned by npm 800 via shell 801 in a new process group (pgid 802)
    let probe = StubProcessTreePortProbe(
        openFilesByPID: [:],
        processInfoByPID: [
            802: RawProcessInfo(pid: 802, ppid: 801, pgid: 802, uid: 501, name: "node"),
            801: RawProcessInfo(pid: 801, ppid: 800, pgid: 801, uid: 501, name: "sh"),
            800: RawProcessInfo(pid: 800, ppid: 1, pgid: 800, uid: 501, name: "npm")
        ]
    )

    let unified = MockUnifiedLogStreamer()
    let service = ProcessLogService(
        portProbe: probe,
        unifiedLogStreamer: unified,
        fileTailer: DiskFileLogTailer(),
        dockerRunner: MockDockerStreamRunner(),
        flushInterval: 0.01
    )
    await service.setIncludeUnifiedLog(false)

    let collector = SnapshotCollector()
    await service.setOnUpdate { snap in
        Task { await collector.update(snap) }
    }

    await service.selectTarget(.hostProcess(pid: 802), supervisedProcesses: [supervised])
    for _ in 0..<40 {
        let snap = await collector.latest
        if snap.entries.contains(where: { $0.source == .supervised }) { break }
        try await Task.sleep(nanoseconds: 15_000_000)
    }

    let snap = await collector.latest
    #expect(snap.activeSources.contains(.supervised))
    #expect(!snap.activeSources.contains(.unifiedLog))
    #expect(snap.entries.contains(where: { $0.message == "vite ready on http://localhost:3000" }))

    await service.stop()
}

@Test func supervisedChunksSurviveBurstSnapshotExitAndSwitch() async throws {
    let service = ProcessLogService(portProbe: StubLogPortProbe(openFilesByPID: [:]),
                                    unifiedLogStreamer: MockUnifiedLogStreamer(), flushInterval: 0.01)
    var proc = SupervisedProcess(workspacePath: "/tmp", command: "node", pid: 202, state: .running,
                                 logBuffer: LogRingBuffer(capacity: 20, lines: ["0"]))
    await service.selectTarget(.hostProcess(pid: 202), supervisedProcesses: [proc])
    let lines = (0...2400).map(String.init)
    await service.appendSupervisedOutput(id: proc.id, lines: lines, total: 2401)
    proc.logBuffer.appendContents(of: lines.dropFirst())
    proc.logBuffer.append("last")
    proc.state = .exited
    await service.notifySupervisedProcesses([proc])
    await service.appendSupervisedOutput(id: proc.id, lines: ["last"], total: 2402)
    for _ in 0..<100 {
        if await service.currentSnapshot().entries.last?.message == "last" { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    let messages = await service.currentSnapshot().entries.map(\.message)
    #expect(messages == lines + ["last"])
    await service.selectTarget(.hostProcess(pid: 303))
    await service.appendSupervisedOutput(id: proc.id, lines: ["stale"], total: 2403)
    #expect(await service.currentSnapshot().entries.isEmpty)
}

@Test func nodeOutputRejectsUnrelatedSourcesEvenWithUnifiedLoggingEnabled() async throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).log")
    try "unrelated\n".write(to: file, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: file) }
    let probe = StubProcessTreePortProbe(
        openFilesByPID: [70: [
            ProcessOpenFile(fd: 1, kind: .characterDevice, path: "/dev/ttys010"),
            ProcessOpenFile(fd: 2, kind: .regularFile, path: file.path),
            ProcessOpenFile(fd: 4, kind: .regularFile, path: file.path)
        ]],
        processInfoByPID: [70: RawProcessInfo(pid: 70, ppid: 1, pgid: 70, uid: 501, name: "node")]
    )
    let unified = MockUnifiedLogStreamer()
    let service = ProcessLogService(portProbe: probe, unifiedLogStreamer: unified)
    let descriptor = ProcessLogTargetDescriptor(target: .hostProcess(pid: 70), serviceLabel: "app")
    await service.selectTargets([descriptor], retainedEntries: [
        LogEntry(sequence: 1, source: .unifiedLog, message: "noise", targetID: descriptor.id)
    ])
    let external = await service.currentSnapshot()
    #expect(external.attachedTTYPath == "/dev/ttys010")
    #expect(external.activeSources.isEmpty)
    #expect(external.entries.isEmpty)
    let wrapper = SupervisedProcess(workspacePath: "/tmp", command: "./wrapper", pid: 70, state: .running,
                                    logBuffer: LogRingBuffer(lines: ["mixed"]))
    await service.selectTargets([descriptor], supervisedProcesses: [wrapper])
    await service.notifySupervisedProcesses([wrapper])
    let wrapperSnapshot = await service.currentSnapshot()
    #expect(wrapperSnapshot.activeSources == [.supervised])
    #expect(wrapperSnapshot.entries.map(\.message) == ["mixed"])
    #expect(wrapperSnapshot.statusMessages.isEmpty)
    #expect(!unified.hasContinuation(forPID: 70))
    var proc = SupervisedProcess(workspacePath: "/tmp", command: "npm run build", pid: 70, state: .running,
                                 logBuffer: LogRingBuffer(lines: ["build"]))
    await service.selectTargets([descriptor], supervisedProcesses: [proc])
    let expected = ["build", "build", "failed"]
    await service.appendSupervisedOutput(id: proc.id, lines: expected, total: 3)
    proc.logBuffer.appendContents(of: expected.dropFirst())
    await service.notifySupervisedProcesses([proc])
    for _ in 0..<100 {
        if await service.currentSnapshot().entries.count >= 3 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let snapshot = await service.currentSnapshot()
    #expect(snapshot.activeSources == [.supervised])
    #expect(snapshot.entries.map(\.message) == expected)
    await service.selectTargets([], supervisedProcesses: [])
    await service.selectTargets([descriptor], supervisedProcesses: [proc], retainedEntries: [
        LogEntry(sequence: 1, source: .file(path: file.path), message: "noise", targetID: descriptor.id),
        LogEntry(sequence: 2, source: .unifiedLog, message: "noise", targetID: descriptor.id)
    ] + Array(snapshot.entries))
    #expect(await service.currentSnapshot().entries.map(\.message) == expected)
    #expect(!unified.hasContinuation(forPID: 70))
}

@Test func npmBurstCoalescesSnapshotsAndPreservesTail() async throws {
    let service = ProcessLogService(portProbe: StubLogPortProbe(openFilesByPID: [:]), flushInterval: 0.1)
    let proc = SupervisedProcess(workspacePath: "/tmp", command: "npm run build", pid: 72, state: .running)
    await service.selectTarget(.hostProcess(pid: 72), supervisedProcesses: [proc])
    let publications = OSAllocatedUnfairLock(initialState: 0)
    await service.setOnUpdate { _ in publications.withLock { $0 += 1 } }
    let lines = (1...50_000).map(String.init)
    for end in stride(from: 250, through: lines.count, by: 250) {
        await service.appendSupervisedOutput(id: proc.id, lines: Array(lines[(end - 250)..<end]), total: UInt64(end))
    }
    for _ in 0..<100 {
        if await service.currentSnapshot().entries.last?.message == lines.last { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let count = publications.withLock { $0 }
    print("npm burst: 50000 lines, \(count) publications")
    let entries = await service.currentSnapshot().entries
    #expect(entries.map(\.message) == Array(lines.suffix(5_000)))
    #expect(count > 0 && count < 20)
}

@Test func supervisedReplayAndConcurrentChunksPrecedeDescriptorInspection() async throws {
    final class HeldProbe: PortProbing, @unchecked Sendable {
        let held = OSAllocatedUnfairLock(initialState: false)
        let release = DispatchSemaphore(value: 0)
        func scanListeners() -> [RawPortSample] { [] }
        func inspectProcess(pid: Int32) -> RawProcessInfo? { nil }
        func inspectOpenFiles(pid: Int32) -> [ProcessOpenFile] {
            held.withLock { $0 = true }
            _ = release.wait(timeout: .now() + 5)
            return []
        }
    }
    let probe = HeldProbe()
    let service = ProcessLogService(portProbe: probe, unifiedLogStreamer: MockUnifiedLogStreamer(), flushInterval: 0.01)
    let proc = SupervisedProcess(workspacePath: "/tmp", command: "python", pid: 120, state: .running,
                                 logBuffer: LogRingBuffer(lines: ["seed"]))
    let selection = Task { await service.selectTarget(.hostProcess(pid: 120), supervisedProcesses: [proc]) }
    for _ in 0..<100 where !probe.held.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
    #expect(probe.held.withLock { $0 })
    #expect(await service.currentSnapshot().entries.map(\.message) == ["seed"])
    await service.appendSupervisedOutput(id: proc.id, startedAt: proc.startedAt.addingTimeInterval(1), lines: ["wrong"], total: 2)
    await service.appendSupervisedOutput(id: proc.id, startedAt: proc.startedAt, lines: ["seed","live"], total: 2)
    for _ in 0..<100 {
        if await service.currentSnapshot().entries.count == 2 { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await service.currentSnapshot().entries.map(\.message) == ["seed", "live"])
    await service.stop()
    probe.release.signal()
    await selection.value
    #expect(await service.currentSnapshot().entries.isEmpty)
}

@Test func pagedSessionSharesCompletePagesAndPreservesFrozenRevisions() async throws {
    let service = ProcessLogService(portProbe: StubLogPortProbe(openFilesByPID: [:]), flushInterval: 0.005)
    let proc = SupervisedProcess(workspacePath: "/tmp", command: "node", pid: 71, state: .running)
    await service.selectTarget(.hostProcess(pid: 71), supervisedProcesses: [proc])
    await service.appendSupervisedOutput(id: proc.id, lines: (1...5000).map(String.init), total: 5000)
    for _ in 0..<100 {
        if await service.currentSnapshot().entryCount == 5000 { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    let first = await service.currentSnapshot()
    #expect(first.pages.sharedTailUpperBound == 8)
    await service.appendSupervisedOutput(id: proc.id, lines: (5001...5020).map(String.init), total: 5020)
    for _ in 0..<100 {
        if await service.currentSnapshot().lastSequence == 5020 { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    let second = await service.currentSnapshot()
    #expect(first.revision < second.revision)
    #if DEBUG
    #expect(first.pages.sharesCompletedPages(with: second.pages))
    #endif
    #expect(first.entries.map(\.sequence) == Array(UInt64(1)...5000))
    #expect(second.entries.map(\.sequence) == Array(UInt64(21)...5020))
    #expect(second.entries.map(\.message) == (21...5020).map(String.init))
}

@MainActor
@Test func stalledMainConsumerReceivesOnlyNewestCompleteRevision() async throws {
    var received: [ProcessLogSessionSnapshot] = []
    let delivery = LogDelivery { received.append($0) }
    var scheduled = 0
    var pages = LogPages<LogEntry>()
    for revision in 1...100 {
        for i in 0..<100 {
            let seq = UInt64((revision-1)*100+i+1)
            pages.append(LogEntry(sequence: seq, timestamp: Date(), source: .supervised, message: "line"))
        }
        pages.trim(to: 1000)
        var snapshot = ProcessLogSessionSnapshot(statusMessages: ["status-\(revision)"])
        snapshot.revision = UInt64(revision)
        snapshot.pages = pages
        if delivery.submit(snapshot) { scheduled += 1 }
    }
    #expect(scheduled == 1)
    for _ in 0..<50 where received.isEmpty { await Task.yield() }
    #expect(received.count == 1)
    #expect(received.first?.entries.map(\.sequence) == Array(UInt64(9001)...10000))
    #expect(received.first?.statusMessages == ["status-100"])
}

@Test func staleClearCannotAffectNewRequestAndClearingCancelsFlush() async throws {
    let service = ProcessLogService(portProbe: StubLogPortProbe(openFilesByPID: [:]), flushInterval: 5)
    let request = UUID()
    let proc = SupervisedProcess(workspacePath: "/tmp", command: "node", pid: 21, state: .running)
    let descriptor = ProcessLogTargetDescriptor(target: .hostProcess(pid: 21), targetID: "pid:21",
                                                serviceLabel: "app", colorIndex: 0)
    await service.selectTargets([descriptor], supervisedProcesses: [proc], requestID: request)
    await service.appendSupervisedOutput(id: proc.id, lines: ["one"], total: 1)
    await service.clearLogs(request: UUID(), epoch: 1)
    #expect(await service.hasScheduledFlush)
    await service.clearLogs(request: request, epoch: 2)
    await service.clearLogs(request: request, epoch: 1)
    #expect(await !service.hasScheduledFlush)
    #expect(await service.currentSnapshot().clearEpoch == 2)
    #expect(await service.currentSnapshot().entryCount == 0)
}

@Test func processLogServiceTracksIsAttachingLifecycleForHostDockerAndReplay() async throws {
    final class SlowDockerRunner: DockerCLIRunning, @unchecked Sendable {
        func resolveDockerExecutable() -> String? { "/opt/homebrew/bin/docker" }
        func runCommand(executable: String, arguments: [String], currentDirectory: String?) async throws -> DockerCommandResult {
            DockerCommandResult(exitCode: 0)
        }
        func streamEvents(executable: String, arguments: [String]) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { $0.finish() }
        }
        func streamLogs(executable: String, arguments: [String]) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { continuation in
                // Keep stream open and silent until cancelled.
                continuation.onTermination = { _ in }
            }
        }
    }

    actor AsyncGate {
        private var continuation: CheckedContinuation<Void, Never>?
        private var isOpen = false
        private(set) var didStart = false

        func waitForOpen() async {
            didStart = true
            if isOpen { return }
            await withCheckedContinuation { cont in
                continuation = cont
            }
        }

        func open() {
            isOpen = true
            continuation?.resume()
            continuation = nil
        }
    }

    final class GatedUnifiedStreamer: UnifiedLogStreaming, @unchecked Sendable {
        let gate = AsyncGate()

        func fetchRecentEntries(pid: Int32, lastWindow: String) async -> (entries: [UnifiedLogEntryPayload], statusNote: String?) {
            await gate.waitForOpen()
            return ([], nil)
        }

        func streamLiveEntries(pid: Int32) -> AsyncStream<UnifiedLogStreamEvent> {
            AsyncStream { $0.finish() }
        }
    }

    // 1. Silent Docker stream sets isAttaching = true initially, then clears after attachTimeout
    let dockerService = ProcessLogService(
        portProbe: StubLogPortProbe(openFilesByPID: [:]),
        dockerRunner: SlowDockerRunner(),
        flushInterval: 0.005,
        attachTimeout: 0.05
    )
    let collector = SnapshotCollector()
    await dockerService.setOnUpdate { snapshot in
        Task { await collector.update(snapshot) }
    }
    let containerTarget = ConsoleTarget.container(containerID: "c-silent", projectName: "app", serviceName: "redis")
    await dockerService.selectTarget(containerTarget)
    #expect(await dockerService.currentSnapshot().isAttaching)

    for _ in 0..<80 {
        if await !dockerService.currentSnapshot().isAttaching { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(await !dockerService.currentSnapshot().isAttaching)
    await dockerService.stop()

    // 2. Host stream stays isAttaching = true while backfill is in-flight, then clears on completion
    let gatedUnified = GatedUnifiedStreamer()
    let hostService = ProcessLogService(
        portProbe: StubLogPortProbe(openFilesByPID: [:]),
        unifiedLogStreamer: gatedUnified,
        flushInterval: 0.005
    )
    let hostSelection = Task { await hostService.selectTarget(.hostProcess(pid: 555)) }
    for _ in 0..<100 where await !gatedUnified.gate.didStart {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await hostService.currentSnapshot().isAttaching)
    await gatedUnified.gate.open()
    await hostSelection.value
    for _ in 0..<100 {
        if await !hostService.currentSnapshot().isAttaching { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await !hostService.currentSnapshot().isAttaching)
    await hostService.stop()

    // 3. Retained replay entries clear isAttaching immediately
    let replayService = ProcessLogService(
        portProbe: StubLogPortProbe(openFilesByPID: [:]),
        dockerRunner: SlowDockerRunner(),
        flushInterval: 0.005,
        attachTimeout: 0.5
    )
    let descriptor = ProcessLogTargetDescriptor(
        target: .hostProcess(pid: 777),
        targetID: "pid:777",
        serviceLabel: "web",
        colorIndex: 0
    )
    let retained = [
        LogEntry(sequence: 1, timestamp: Date(), source: .supervised, message: "ready", targetID: "pid:777")
    ]
    await replayService.selectTargets([descriptor], retainedEntries: retained)
    #expect(await !replayService.currentSnapshot().isAttaching)
    await replayService.stop()
}

@Test func supervisedTargetSwitchSeedsImmediatelyWithoutEmptySnapshotFlashAndReconcilesDelta() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-log-seed-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let supervisor = ProcessSupervisor(portProbe: StubLogPortProbe(openFilesByPID: [:]), shellPathOverride: "/bin/sh", shellFlag: "-c")
    let service = ProcessLogService(
        portProbe: StubLogPortProbe(openFilesByPID: [:]),
        unifiedLogStreamer: MockUnifiedLogStreamer(),
        supervisor: supervisor,
        flushInterval: 0.01
    )
    await service.setIncludeUnifiedLog(false)

    let snapshots = OSAllocatedUnfairLock(initialState: [ProcessLogSessionSnapshot]())
    await service.setOnUpdate { snapshot in
        snapshots.withLock { $0.append(snapshot) }
    }

    let procA = try await supervisor.launchSupervised(
        command: "printf 'a-1\\na-2\\n'; sleep 30",
        workingDirectory: tempDir.path,
        port: nil
    )
    let procB = try await supervisor.launchSupervised(
        command: "printf 'b-1\\nb-2\\nb-3\\n'; sleep 30",
        workingDirectory: tempDir.path,
        port: nil
    )
    defer {
        Task { await supervisor.stopAll() }
    }

    for _ in 0..<40 {
        let all = await supervisor.allSupervisedProcesses()
        let aCount = all.first(where: { $0.id == procA.id })?.logBuffer.count ?? 0
        let bCount = all.first(where: { $0.id == procB.id })?.logBuffer.count ?? 0
        if aCount == 2 && bCount == 3 { break }
        try await Task.sleep(for: .milliseconds(25))
    }

    let currentAll = await supervisor.allSupervisedProcesses()
    let liveA = try #require(currentAll.first(where: { $0.id == procA.id }))
    let liveB = try #require(currentAll.first(where: { $0.id == procB.id }))
    #expect(liveA.logBuffer.count == 2)
    #expect(liveB.logBuffer.count == 3)

    // 1. Switch to A -> very first snapshot for reqA must already have A's entries and isAttaching == false
    let reqA = UUID()
    let descA = ProcessLogTargetDescriptor(
        target: .hostProcess(pid: try #require(liveA.pid)),
        targetID: "pid:\(liveA.pid!)",
        serviceLabel: "svc-a"
    )
    await service.selectTargets([descA], supervisedProcesses: [liveA, liveB], requestID: reqA)
    let emittedA = snapshots.withLock { $0.filter { $0.requestID == reqA } }
    #expect(!emittedA.isEmpty)
    #expect(emittedA.first?.entries.map(\.message) == ["a-1", "a-2"])
    #expect(emittedA.first?.isAttaching == false)

    // 2. Switch to B with a stale providedSupervised snapshot (only b-1) -> seeds b-1 immediately without empty flash,
    //    then reconciles delta (b-2, b-3) from supervisor with zero duplicates or dropped lines.
    var staleB = liveB
    staleB.logBuffer = LogRingBuffer(capacity: SupervisedProcess.defaultLogCapacity, lines: ["b-1"], totalAppendedCount: 1)
    let reqB = UUID()
    let descB = ProcessLogTargetDescriptor(
        target: .hostProcess(pid: try #require(liveB.pid)),
        targetID: "pid:\(liveB.pid!)",
        serviceLabel: "svc-b"
    )
    await service.selectTargets([descB], supervisedProcesses: [liveA, staleB], requestID: reqB)
    let emittedB = snapshots.withLock { $0.filter { $0.requestID == reqB } }
    #expect(!emittedB.isEmpty)
    #expect(emittedB.first?.entries.map(\.message) == ["b-1"])
    #expect(emittedB.first?.isAttaching == false)
    #expect(await service.currentSnapshot().entries.map(\.message) == ["b-1", "b-2", "b-3"])

    // 3. Switch back to A -> first snapshot immediately has A's entries, zero B bleed-through
    let reqA2 = UUID()
    await service.selectTargets([descA], supervisedProcesses: [liveA, liveB], requestID: reqA2)
    let emittedA2 = snapshots.withLock { $0.filter { $0.requestID == reqA2 } }
    #expect(emittedA2.first?.entries.map(\.message) == ["a-1", "a-2"])
    #expect(emittedA2.first?.isAttaching == false)

    await supervisor.stopAll()
    await service.stop()
}

@Test func externalHostTargetPublishesTTYInspectionAndLiveStreamConcurrentlyWithSlowBackfill() async throws {
    actor BackfillGate {
        private var continuation: CheckedContinuation<Void, Never>?
        private var opened = false
        private(set) var started = false

        func wait() async {
            started = true
            if opened { return }
            await withCheckedContinuation { continuation = $0 }
        }

        func open() {
            opened = true
            continuation?.resume()
            continuation = nil
        }
    }

    final class ConcurrentUnifiedStreamer: UnifiedLogStreaming, @unchecked Sendable {
        let gate = BackfillGate()
        private let lock = NSLock()
        private var continuations: [Int32: AsyncStream<UnifiedLogStreamEvent>.Continuation] = [:]
        var cancelledPIDs: [Int32] = []

        func fetchRecentEntries(pid: Int32, lastWindow: String) async -> (entries: [UnifiedLogEntryPayload], statusNote: String?) {
            if pid == 901 {
                await gate.wait()
            }
            return ([], nil)
        }

        func streamLiveEntries(pid: Int32) -> AsyncStream<UnifiedLogStreamEvent> {
            AsyncStream { cont in
                self.lock.lock()
                self.continuations[pid] = cont
                self.lock.unlock()
                cont.onTermination = { _ in
                    self.lock.lock()
                    self.cancelledPIDs.append(pid)
                    self.continuations.removeValue(forKey: pid)
                    self.lock.unlock()
                }
            }
        }

        func hasContinuation(forPID pid: Int32) -> Bool {
            lock.withLock { continuations[pid] != nil }
        }

        func emit(_ event: UnifiedLogStreamEvent, forPID pid: Int32) {
            let cont = lock.withLock { continuations[pid] }
            cont?.yield(event)
        }
    }

    let probe = StubLogPortProbe(openFilesByPID: [
        901: [ProcessOpenFile(fd: 1, kind: .characterDevice, path: "/dev/ttys012")],
        902: [ProcessOpenFile(fd: 1, kind: .characterDevice, path: "/dev/ttys013")]
    ])
    let unified = ConcurrentUnifiedStreamer()
    let service = ProcessLogService(
        portProbe: probe,
        unifiedLogStreamer: unified,
        flushInterval: 0.01
    )

    // selectTarget completes immediately without blocking behind fetchRecentEntries(pid: 901)
    await service.selectTarget(.hostProcess(pid: 901))

    for _ in 0..<80 {
        if await unified.gate.started && unified.hasContinuation(forPID: 901) { break }
        try await Task.sleep(for: .milliseconds(5))
    }

    let midAttachSnap = await service.currentSnapshot()
    #expect(midAttachSnap.attachedTTYPath == "/dev/ttys012")
    #expect(midAttachSnap.streamInspection?.stdout.ttyPath == "/dev/ttys012")
    #expect(midAttachSnap.isAttaching)
    #expect(unified.hasContinuation(forPID: 901))

    // Live events arrive even while historical backfill is still running
    unified.emit(.entry(UnifiedLogEntryPayload(timestamp: Date(), severity: .info, message: "live-while-backfilling")), forPID: 901)
    for _ in 0..<50 {
        if await service.currentSnapshot().entries.map(\.message).contains("live-while-backfilling") { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(await service.currentSnapshot().entries.map(\.message) == ["live-while-backfilling"])

    // Switching targets promptly cancels 901's backfill + live stream
    await service.selectTarget(.hostProcess(pid: 902))
    for _ in 0..<50 {
        let cancelled = unified.cancelledPIDs.contains(901)
        let snap902 = await service.currentSnapshot()
        if cancelled && !snap902.isAttaching && snap902.attachedTTYPath == "/dev/ttys013" { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    await unified.gate.open()
    #expect(unified.cancelledPIDs.contains(901))
    #expect(await service.currentSnapshot().attachedTTYPath == "/dev/ttys013")
    #expect(await !service.currentSnapshot().isAttaching)

    await service.stop()
}
