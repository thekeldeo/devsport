import Foundation
import Testing
@testable import DevBarCore

private final class SpyConsolePortProbe: PortProbing, @unchecked Sendable {
    private let lock = NSLock()
    var listenerSamples: [RawPortSample] = []
    var allProcessSamples: [RawProcessSample] = []
    var openFilesByPID: [Int32: [ProcessOpenFile]] = [:]
    var scanAllProcessesCallCount = 0

    func scanListeners() -> [RawPortSample] {
        lock.withLock { listenerSamples }
    }

    func inspectProcess(pid: Int32) -> RawProcessInfo? {
        lock.withLock {
            allProcessSamples.first { $0.process.pid == pid }?.process
                ?? listenerSamples.first { $0.process.pid == pid }?.process
        }
    }

    func scanAllProcesses() -> [RawProcessSample] {
        lock.withLock {
            scanAllProcessesCallCount += 1
            return allProcessSamples
        }
    }

    func inspectOpenFiles(pid: Int32) -> [ProcessOpenFile] {
        lock.withLock { openFilesByPID[pid] ?? [] }
    }
}

private struct InMemoryConsolePrefsStore: PreferencesPersisting {
    func load() -> AppPreferences { AppPreferences() }
    func save(_ preferences: AppPreferences) throws {}
}

private final class MockConsoleUnifiedLogStreamer: UnifiedLogStreaming, @unchecked Sendable {
    private let lock = NSLock()
    var recentByPID: [Int32: [UnifiedLogEntryPayload]] = [:]
    var continuationsByPID: [Int32: AsyncStream<UnifiedLogStreamEvent>.Continuation] = [:]

    func fetchRecentEntries(pid: Int32, lastWindow: String) async -> (entries: [UnifiedLogEntryPayload], statusNote: String?) {
        let entries = lock.withLock { recentByPID[pid] ?? [] }
        return (entries, entries.isEmpty ? "No recent Unified Log entries recorded for PID \(pid)." : nil)
    }

    func streamLiveEntries(pid: Int32) -> AsyncStream<UnifiedLogStreamEvent> {
        AsyncStream { continuation in
            self.lock.lock()
            self.continuationsByPID[pid] = continuation
            self.lock.unlock()
            continuation.onTermination = { _ in
                self.lock.lock()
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

@MainActor
@Test func runtimeStoreConsoleWindowOpenDrivesAdaptivePollingAndAllProcessRefresh() async throws {
    let probe = SpyConsolePortProbe()
    probe.listenerSamples = [
        RawPortSample(
            port: 3000,
            process: RawProcessInfo(pid: 100, ppid: 1, pgid: 100, uid: 501, name: "node"),
            cpuPercent: 4.5
        )
    ]
    probe.allProcessSamples = [
        RawProcessSample(
            process: RawProcessInfo(pid: 1, ppid: 0, pgid: 1, uid: 0, name: "launchd"),
            cpuPercent: 0.2
        ),
        RawProcessSample(
            process: RawProcessInfo(pid: 100, ppid: 1, pgid: 100, uid: 501, name: "node"),
            cpuPercent: 4.5
        ),
        RawProcessSample(
            process: RawProcessInfo(pid: 200, ppid: 1, pgid: 200, uid: 501, name: "Finder"),
            cpuPercent: 1.2
        )
    ]

    let store = RuntimeStore(
        preferencesStore: InMemoryConsolePrefsStore(),
        portProbe: probe,
        currentUIDProvider: { 501 },
        openPollInterval: 2.0,
        closedPollInterval: 15.0
    )

    // Closed window: refreshNow does not scan all processes
    await store.refreshNow()
    #expect(probe.scanAllProcessesCallCount == 0)
    #expect(store.allProcesses.isEmpty)
    #expect(store.currentPollInterval == 15.0)

    // Opening console window accelerates polling to 2.0s and enables allProcesses scan
    store.setConsoleWindowOpen(true)
    #expect(store.isConsoleWindowOpen)
    #expect(store.currentPollInterval == 2.0)

    await store.refreshNow()
    #expect(probe.scanAllProcessesCallCount == 1)
    #expect(store.allProcesses.map(\.pid) == [1, 100, 200])
    #expect(store.allProcesses.first { $0.pid == 100 }?.listeningPorts == [3000])

    // Closing console while popover is open keeps openPollInterval
    store.setPopoverOpen(true)
    store.setConsoleWindowOpen(false)
    #expect(store.currentPollInterval == 2.0)

    // Closing popover too reverts to closedPollInterval
    store.setPopoverOpen(false)
    #expect(store.currentPollInterval == 15.0)
}

@MainActor
@Test func runtimeStoreConsoleSidebarScopeSearchSortAndContainers() async throws {
    let probe = SpyConsolePortProbe()
    probe.listenerSamples = [
        RawPortSample(
            port: 3000,
            process: RawProcessInfo(
                pid: 4821,
                ppid: 1,
                pgid: 4821,
                uid: 501,
                name: "node",
                workingDirectory: "/Users/dev/web",
                commandLine: "pnpm dev"
            ),
            cpuPercent: 8.5
        )
    ]
    probe.allProcessSamples = [
        RawProcessSample(
            process: RawProcessInfo(pid: 88, ppid: 0, pgid: 88, uid: 0, name: "WindowServer"),
            cpuPercent: 14.0
        ),
        RawProcessSample(
            process: RawProcessInfo(
                pid: 4821,
                ppid: 1,
                pgid: 4821,
                uid: 501,
                name: "node",
                workingDirectory: "/Users/dev/web",
                commandLine: "pnpm dev",
                memoryBytes: 300_000_000
            ),
            cpuPercent: 8.5
        ),
        RawProcessSample(
            process: RawProcessInfo(
                pid: 900,
                ppid: 1,
                pgid: 900,
                uid: 501,
                name: "Finder",
                memoryBytes: 500_000_000
            ),
            cpuPercent: 1.0
        )
    ]

    let store = RuntimeStore(
        preferencesStore: InMemoryConsolePrefsStore(),
        portProbe: probe,
        currentUIDProvider: { 501 }
    )
    #expect(store.consoleScope == .portsAndContainers)
    store.setConsoleWindowOpen(true)
    await store.applyComposeSnapshot(
        stacks: [
            ComposeStack(
                projectName: "saas",
                workingDirectory: "/Users/dev/web",
                status: .running,
                services: [
                    ComposeServiceInstance(containerID: "pg-1", serviceName: "postgres", state: "running", publishedPorts: [5432])
                ]
            )
        ],
        ports: [],
        daemonOnline: true
    )

    // 0. Default scope is Ports & Docker and excludes non-port processes
    #expect(store.consoleScope == .portsAndContainers)
    #expect(store.filteredConsoleProcesses.map(\.pid) == [4821])
    #expect(store.filteredConsoleContainers.map(\.serviceName) == ["postgres"])

    // 1. All scope sorted by CPU descending
    store.consoleScope = .all
    store.consoleSortOrder = .cpu
    #expect(store.filteredConsoleProcesses.map(\.pid) == [88, 4821, 900])

    // 2. User scope excludes UID 0 WindowServer
    store.consoleScope = .user
    #expect(store.filteredConsoleProcesses.map(\.pid) == [4821, 900])

    // 3. Ports & Docker scope shows port-owning processes
    store.consoleScope = .portsAndContainers
    #expect(store.filteredConsoleProcesses.map(\.pid) == [4821])
    #expect(store.filteredConsoleContainers.map(\.serviceName) == ["postgres"])

    // 4. Sort by memory, name, pid under .all
    store.consoleScope = .all
    store.consoleSortOrder = .memory
    #expect(store.filteredConsoleProcesses.first?.pid == 900)
    store.consoleSortOrder = .name
    #expect(store.filteredConsoleProcesses.map(\.name) == ["Finder", "node", "WindowServer"])
    store.consoleSortOrder = .pid
    #expect(store.filteredConsoleProcesses.map(\.pid) == [88, 900, 4821])

    // 5. Search by PID, name, port, and container service
    store.consoleSearchQuery = "4821"
    #expect(store.filteredConsoleProcesses.map(\.pid) == [4821])
    #expect(store.consoleRuntimeLayout.projects.map(\.title) == ["web"])
    #expect(store.consoleRuntimeLayout.projects.first?.processes.map(\.pid) == [4821])
    #expect(store.consoleRuntimeLayout.other.isEmpty)

    store.consoleSearchQuery = "postgres"
    #expect(store.filteredConsoleProcesses.isEmpty)
    #expect(store.filteredConsoleContainers.map(\.containerID) == ["pg-1"])
    #expect(store.consoleRuntimeLayout.projects.map(\.title) == ["web"])
    #expect(store.consoleRuntimeLayout.projects.first?.containers.map(\.containerID) == ["pg-1"])
    #expect(store.consoleRuntimeLayout.other.isEmpty)

    // 6. Console layout applies scope before grouping and sort order within groups
    store.consoleSearchQuery = ""
    store.consoleScope = .user
    store.consoleSortOrder = .pid
    let userLayout = store.consoleRuntimeLayout
    #expect(userLayout.projects.map(\.title) == ["web"])
    #expect(userLayout.other.map(\.title) == ["Finder"])
}

@MainActor
@Test func runtimeStoreOpenConsoleRoutingAndLogFilteringPauseAndClear() async throws {
    let probe = SpyConsolePortProbe()
    let unified = MockConsoleUnifiedLogStreamer()
    unified.recentByPID[4821] = [
        UnifiedLogEntryPayload(timestamp: Date(), severity: .info, subsystem: "http", message: "request started"),
        UnifiedLogEntryPayload(timestamp: Date(), severity: .error, subsystem: "db", message: "connection timeout on pool"),
        UnifiedLogEntryPayload(timestamp: Date(), severity: .fault, subsystem: "db", message: "unrecoverable timeout")
    ]

    let logService = ProcessLogService(
        portProbe: probe,
        unifiedLogStreamer: unified,
        fileTailer: DiskFileLogTailer(),
        flushInterval: 0.01
    )

    let store = RuntimeStore(
        preferencesStore: InMemoryConsolePrefsStore(),
        portProbe: probe,
        processLogService: logService,
        currentUIDProvider: { 501 }
    )

    var openCallbackInvokedCount = 0
    store.onOpenConsoleWindow = {
        openCallbackInvokedCount += 1
    }

    let hostPort = ListeningPort(port: 3000, pid: 4821, processName: "node", tier: .workspaceOwned)
    store.setConsoleWindowOpen(true)
    store.openConsole(for: hostPort)

    #expect(openCallbackInvokedCount == 1)
    #expect(store.selectedConsoleTarget == .hostProcess(pid: 4821))

    for _ in 0..<40 {
        if store.logSession.entries.count == 3 { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }
    #expect(store.logSession.entries.count == 3)

    // Filter by Error severity + "timeout" search query
    store.minimumLogSeverity = .error
    store.logSearchQuery = "timeout"
    #expect(store.filteredConsoleLogEntries.count == 2)
    #expect(store.filteredConsoleLogEntries.allSatisfy { $0.severity >= .error && $0.message.contains("timeout") })

    // Pause tail still buffers background entries
    store.isLogTailPaused = true
    for _ in 0..<40 {
        if unified.hasContinuation(forPID: 4821) { break }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    unified.emit(
        .entry(UnifiedLogEntryPayload(timestamp: Date(), severity: .error, message: "late timeout while paused")),
        forPID: 4821
    )
    for _ in 0..<40 {
        if store.logSession.entries.count == 4 { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }
    #expect(store.logSession.entries.count == 4)
    #expect(store.filteredConsoleLogEntries.count == 3)

    // Clear logs empties buffer
    store.clearConsoleLogs()
    #expect(store.logSession.entries.isEmpty)

    // Deep-link to Compose service port routes to .container target
    let composePort = ListeningPort(
        id: "compose:5432:c-db-1:postgres",
        port: 5432,
        pid: 0,
        processName: "postgres (compose)",
        tier: .workspaceOwned,
        source: .composeService,
        composeProjectName: "my-saas",
        composeServiceName: "postgres",
        isRestartable: false
    )
    store.openConsole(for: composePort)
    #expect(openCallbackInvokedCount == 2)
    #expect(store.selectedConsoleTarget == .container(containerID: "c-db-1", projectName: "my-saas", serviceName: "postgres"))
}

@MainActor
@Test func runtimeStoreTTYSurfacingAndSupervisedRelaunchTransitionsTarget() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-tty-relaunch-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // Spawn an unsupervised child python process (sleeping)
    let extProc = Process()
    extProc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    extProc.arguments = ["-u", "-c", "import time; time.sleep(30)"]
    extProc.currentDirectoryURL = tempDir
    extProc.standardOutput = Pipe()
    extProc.standardError = Pipe()
    try extProc.run()
    defer {
        if extProc.isRunning {
            extProc.terminate()
            extProc.waitUntilExit()
        }
    }

    let extPID = extProc.processIdentifier
    let probe = SpyConsolePortProbe()
    probe.allProcessSamples = [
        RawProcessSample(
            process: RawProcessInfo(
                pid: extPID,
                ppid: getpid(),
                pgid: extPID,
                uid: getuid(),
                name: "python3",
                workingDirectory: tempDir.path,
                commandLine: "/usr/bin/python3 -u -c \"import time; print('SUPERVISED_OK', flush=True); time.sleep(30)\""
            ),
            cpuPercent: 0.5
        )
    ]
    probe.openFilesByPID[extPID] = [
        ProcessOpenFile(fd: 1, kind: .characterDevice, path: "/dev/ttys004"),
        ProcessOpenFile(fd: 2, kind: .characterDevice, path: "/dev/ttys004")
    ]

    let supervisor = ProcessSupervisor(portProbe: probe, shellPathOverride: "/bin/zsh", shellFlag: "-lc")
    let logService = ProcessLogService(
        portProbe: probe,
        unifiedLogStreamer: MockConsoleUnifiedLogStreamer(),
        fileTailer: DiskFileLogTailer(),
        supervisor: supervisor,
        flushInterval: 0.01
    )

    let store = RuntimeStore(
        preferencesStore: InMemoryConsolePrefsStore(),
        portProbe: probe,
        supervisor: supervisor,
        processLogService: logService
    )

    store.setConsoleWindowOpen(true)
    await store.refreshNow()
    store.selectConsoleTarget(.hostProcess(pid: extPID))

    for _ in 0..<40 {
        if store.logSession.attachedTTYPath == "/dev/ttys004" { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }

    #expect(store.logSession.attachedTTYPath == "/dev/ttys004")
    #expect(store.relaunchCandidateForSelectedProcess != nil)

    await store.relaunchSelectedProcessSupervised()

    let procs = await supervisor.allSupervisedProcesses()
    let relaunched = try #require(procs.first)
    let newPID = try #require(relaunched.pid)
    #expect(newPID != extPID)
    #expect(store.selectedConsoleTarget == .hostProcess(pid: newPID))

    for _ in 0..<40 {
        if store.logSession.entries.contains(where: { $0.message == "SUPERVISED_OK" }) { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }
    #expect(store.logSession.entries.contains(where: { $0.message == "SUPERVISED_OK" }))
    #expect(store.logSession.attachedTTYPath == nil)

    await supervisor.stopAll(gracePeriod: 0.2)
}

@MainActor
@Test func runtimeStoreOpenConsoleAndSelectTargetExpandContainingGroup() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-deeplink-\(UUID().uuidString)", isDirectory: true)
    let projectDir = tempBase.appendingPathComponent("my-saas", isDirectory: true)
    try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let canonicalProject = CanonicalPath.resolve(projectDir.path)
    let probe = SpyConsolePortProbe()
    let nodeProc = RawProcessInfo(
        pid: 4821,
        ppid: 1,
        pgid: 4821,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: canonicalProject,
        commandLine: "pnpm dev"
    )
    let chromeProc = RawProcessInfo(
        pid: 9200,
        ppid: 1,
        pgid: 9200,
        uid: 501,
        name: "Google Chrome",
        executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        workingDirectory: "/"
    )
    probe.listenerSamples = [
        RawPortSample(port: 3000, process: nodeProc, cpuPercent: 5.0)
    ]
    probe.allProcessSamples = [
        RawProcessSample(process: nodeProc, cpuPercent: 5.0),
        RawProcessSample(process: chromeProc, cpuPercent: 2.0)
    ]

    let store = RuntimeStore(
        preferencesStore: InMemoryConsolePrefsStore(),
        portProbe: probe,
        currentUIDProvider: { 501 }
    )
    await store.refreshNow()

    let projectGroupID = RuntimeGroupID.project(folderPath: canonicalProject)
    let chromeGroupID = RuntimeGroupID(rawValue: "app:/Applications/Google Chrome.app")

    // Collapse the project group explicitly; Chrome starts collapsed by default
    store.setGroupExpanded(projectGroupID, false)
    #expect(store.isGroupExpanded(projectGroupID, kind: .project) == false)
    #expect(store.isGroupExpanded(chromeGroupID, kind: .app) == false)

    // Deep-link from menu bar via openConsole(for: port) while console window wasn't open yet
    let port3000 = try #require(store.hostPorts.first { $0.port == 3000 })
    store.openConsole(for: port3000)

    #expect(store.isGroupExpanded(projectGroupID, kind: .project) == true)
    #expect(store.selectedConsoleTarget == .hostProcess(pid: 4821))

    // Also verify selectConsoleTarget expands a collapsed Other app group
    store.setConsoleWindowOpen(true)
    await store.refreshNow()
    store.selectConsoleTarget(.hostProcess(pid: 9200))
    #expect(store.isGroupExpanded(chromeGroupID, kind: .app) == true)
    #expect(store.selectedConsoleTarget == .hostProcess(pid: 9200))
}
