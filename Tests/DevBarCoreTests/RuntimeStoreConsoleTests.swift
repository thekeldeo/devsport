import Foundation
import Testing
@testable import DevBarCore

private final class SpyConsolePortProbe: PortProbing, @unchecked Sendable {
    private let lock = NSLock()
    var listenerSamples: [RawPortSample] = []
    var allProcessSamples: [RawProcessSample] = []
    var openFilesByPID: [Int32: [ProcessOpenFile]] = [:]
    private var scans = 0
    private var listenerScans = 0
    private var inspectCalls = 0
    private var gate: DispatchSemaphore?
    var scanAllProcessesCallCount: Int { lock.withLock { scans } }
    var scanListenersCallCount: Int { lock.withLock { listenerScans } }
    var inspectProcessCallCount: Int { lock.withLock { inspectCalls } }

    func delayNextInventory() -> DispatchSemaphore {
        let signal = DispatchSemaphore(value: 0)
        lock.withLock { gate = signal }
        return signal
    }

    @MainActor func waitForScan(_ number: Int) async throws {
        for _ in 0..<200 {
            if scanAllProcessesCallCount >= number { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Inventory did not start")
    }

    func scanListeners() -> [RawPortSample] {
        lock.withLock { listenerScans += 1; return listenerSamples }
    }

    func inspectProcess(pid: Int32) -> RawProcessInfo? {
        lock.withLock {
            inspectCalls += 1
            return allProcessSamples.first { $0.process.pid == pid }?.process
                ?? listenerSamples.first { $0.process.pid == pid }?.process
        }
    }

    func scanAllProcesses() -> [RawProcessSample] {
        let (samples, signal) = lock.withLock {
            scans += 1
            defer { gate = nil }
            return (allProcessSamples, gate)
        }
        if signal?.wait(timeout: .now() + 5) == .timedOut { Issue.record("Inventory gate timed out") }
        return samples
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
    let nodeProc = RawProcessInfo(
        pid: 4821,
        ppid: 1,
        pgid: 4821,
        uid: 501,
        name: "node",
        workingDirectory: "/Users/dev/web",
        commandLine: "pnpm dev",
        memoryBytes: 300_000_000
    )
    let redisProc = RawProcessInfo(
        pid: 4822,
        ppid: 1,
        pgid: 4822,
        uid: 501,
        name: "redis-server",
        executablePath: "/opt/homebrew/bin/redis-server",
        workingDirectory: "/opt/homebrew/var",
        memoryBytes: 120_000_000
    )
    let dockerProxyProc = RawProcessInfo(
        pid: 4900,
        ppid: 1,
        pgid: 4900,
        uid: 501,
        name: "com.docker.backend",
        executablePath: "/Applications/Docker.app/Contents/MacOS/com.docker.backend",
        workingDirectory: "/",
        memoryBytes: 600_000_000
    )
    let figmaProc = RawProcessInfo(
        pid: 5100,
        ppid: 1,
        pgid: 5100,
        uid: 501,
        name: "Figma",
        executablePath: "/Applications/Figma.app/Contents/MacOS/Figma",
        workingDirectory: "/",
        memoryBytes: 450_000_000
    )
    probe.listenerSamples = [
        RawPortSample(port: 3000, process: nodeProc, cpuPercent: 8.5),
        RawPortSample(port: 6379, process: redisProc, cpuPercent: 2.0),
        RawPortSample(port: 54320, process: dockerProxyProc, cpuPercent: 1.5),
        RawPortSample(port: 44950, process: figmaProc, cpuPercent: 3.0)
    ]
    probe.allProcessSamples = [
        RawProcessSample(
            process: RawProcessInfo(pid: 88, ppid: 0, pgid: 88, uid: 0, name: "WindowServer"),
            cpuPercent: 14.0
        ),
        RawProcessSample(process: nodeProc, cpuPercent: 8.5),
        RawProcessSample(process: redisProc, cpuPercent: 2.0),
        RawProcessSample(process: dockerProxyProc, cpuPercent: 1.5),
        RawProcessSample(process: figmaProc, cpuPercent: 3.0),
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
    _ = store.createSavedProject(
        name: "My SaaS",
        processes: [SavedProjectProcess(name: "api", command: "npm start", workingDirectory: "/Users/dev/api", port: 4000)]
    )
    #expect(store.consoleTab == .dev)
    store.setConsoleWindowOpen(true)
    await store.applyComposeSnapshot(
        stacks: [
            ComposeStack(
                projectName: "saas",
                workingDirectory: "/Users/dev/web",
                status: .running,
                services: [
                    ComposeServiceInstance(
                        containerID: "pg-1",
                        serviceName: "postgres",
                        imageName: "postgres:16-alpine",
                        state: "running",
                        publishedPorts: [5432]
                    ),
                    ComposeServiceInstance(
                        containerID: "web-1",
                        serviceName: "nginx",
                        imageName: "nginx:alpine",
                        state: "running",
                        publishedPorts: [8080]
                    ),
                    ComposeServiceInstance(
                        containerID: "pg-exited",
                        serviceName: "postgres-backup",
                        imageName: "postgres:16-alpine",
                        state: "exited",
                        publishedPorts: []
                    ),
                    ComposeServiceInstance(
                        containerID: "pg-restarting",
                        serviceName: "primary",
                        imageName: "example/storage:latest",
                        state: "restarting",
                        publishedPorts: [5432]
                    ),
                    ComposeServiceInstance(
                        containerID: "worker-exited",
                        serviceName: "worker",
                        imageName: "alpine",
                        state: "exited",
                        publishedPorts: []
                    )
                ]
            )
        ],
        ports: [],
        standaloneContainers: [
            ConsoleSidebarContainerItem(
                containerID: "minio-1",
                projectName: "Standalone",
                serviceName: "storage",
                imageName: "minio/minio:latest",
                state: "running",
                publishedPorts: [9000],
                workingDirectory: ""
            ),
            ConsoleSidebarContainerItem(
                containerID: "minio-created",
                projectName: "Standalone",
                serviceName: "storage-backup",
                imageName: "minio/minio:latest",
                state: "created",
                publishedPorts: [],
                workingDirectory: ""
            )
        ],
        daemonOnline: true
    )

    // 0. Default tab is .dev, excludes non-listening processes (88, 900), DBs (redis), Docker items, and Other app ports
    #expect(store.consoleTab == .dev)
    #expect(store.consoleSavedProjects.map(\.project.name) == ["My SaaS"])
    #expect(store.filteredConsoleProcesses.map(\.pid) == [4821])
    #expect(store.filteredConsoleContainers.isEmpty)

    // 1. Sort by memory, name, pid within .dev tab
    store.consoleSortOrder = .memory
    #expect(store.filteredConsoleProcesses.map(\.pid) == [4821])
    store.consoleSortOrder = .name
    #expect(store.filteredConsoleProcesses.map(\.name) == ["node"])
    store.consoleSortOrder = .pid
    #expect(store.filteredConsoleProcesses.map(\.pid) == [4821])

    // 2. Search within .dev does not leak DB, Docker, or Other items
    store.consoleSearchQuery = "postgres"
    #expect(store.filteredConsoleProcesses.isEmpty)
    #expect(store.filteredConsoleContainers.isEmpty)
    store.consoleSearchQuery = "Figma"
    #expect(store.filteredConsoleProcesses.isEmpty)

    store.consoleSearchQuery = "4821"
    #expect(store.filteredConsoleProcesses.map(\.pid) == [4821])
    #expect(store.consoleRuntimeLayout.projects.map(\.title) == ["web"])
    #expect(store.consoleRuntimeLayout.projects.first?.processes.map(\.pid) == [4821])
    #expect(store.consoleRuntimeLayout.other.isEmpty)
    store.consoleSearchQuery = ""

    // 3. DB tab omits Saved Projects, shows host DBs (redis-server) + Docker DB containers (Compose postgres + standalone minio)
    store.consoleTab = .databases
    #expect(store.consoleSavedProjects.isEmpty)
    #expect(store.filteredConsoleProcesses.map(\.pid) == [4822])
    #expect(Set(store.filteredConsoleContainers.map(\.containerID)) == ["pg-1", "pg-restarting", "minio-1"])
    let dbLayout = store.consoleRuntimeLayout
    let workspaceDBContainers = dbLayout.projects.first { $0.title == "web" }?.containers ?? []
    #expect(Set(workspaceDBContainers.map(\.containerID)) == ["pg-1", "pg-restarting"])
    #expect(dbLayout.other.contains { $0.containers.map(\.containerID) == ["minio-1"] })
    #expect((dbLayout.projects + dbLayout.other).flatMap(\.processes).map(\.pid) == [4822])

    store.consoleSearchQuery = "minio"
    #expect(store.filteredConsoleProcesses.isEmpty)
    #expect(store.filteredConsoleContainers.map(\.containerID) == ["minio-1"])
    store.consoleSearchQuery = ""

    // 4. Docker tab omits Saved Projects and DB containers, shows non-DB containers + Docker proxy ports
    store.consoleTab = .docker
    #expect(store.consoleSavedProjects.isEmpty)
    #expect(store.filteredConsoleProcesses.map(\.pid) == [4900])
    #expect(store.filteredConsoleContainers.map(\.serviceName) == ["nginx", "worker"])

    store.consoleSearchQuery = "nginx"
    #expect(store.filteredConsoleProcesses.isEmpty)
    #expect(store.filteredConsoleContainers.map(\.containerID) == ["web-1"])
    #expect(store.consoleRuntimeLayout.projects.map(\.title) == ["web"])
    #expect(store.consoleRuntimeLayout.projects.first?.containers.map(\.containerID) == ["web-1"])
    store.consoleSearchQuery = ""

    // 5. Other tab omits Saved Projects and containers, shows Other app listening ports (Figma)
    store.consoleTab = .other
    #expect(store.consoleSavedProjects.isEmpty)
    #expect(store.filteredConsoleContainers.isEmpty)
    #expect(store.filteredConsoleProcesses.map(\.pid) == [5100])
    #expect(store.consoleRuntimeLayout.other.map(\.title) == ["Figma"])
}

@MainActor
@Test func runtimeStoreUntargetedConsoleReopenDefaultsToDevAndKeepsExplicitRouting() {
    let store = RuntimeStore(
        preferencesStore: InMemoryConsolePrefsStore(),
        portProbe: SpyConsolePortProbe(),
        currentUIDProvider: { 501 }
    )
    var openedTabs: [RuntimeTab] = []
    store.onOpenConsoleWindow = { openedTabs.append(store.consoleTab) }
    defer { store.onOpenConsoleWindow = nil }

    store.setConsoleWindowOpen(true)
    store.consoleTab = .other
    store.openConsoleWindow()
    #expect(openedTabs == [.other])

    store.setConsoleWindowOpen(false)
    store.openConsoleWindow()
    #expect(openedTabs == [.other, .dev])

    let database = ConsoleTarget.container(containerID: "db-1", projectName: "local", serviceName: "postgres")
    store.openConsole(for: database)
    #expect(openedTabs == [.other, .dev, .databases])
    #expect(store.selectedConsoleTarget == database)

    let stack = ComposeStack(projectName: "local", workingDirectory: "/Users/dev/web", status: .stopped)
    store.openConsole(for: stack)
    #expect(openedTabs == [.other, .dev, .databases, .docker])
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
    store.processLogsOnly = false

    var openCallbackInvokedCount = 0
    store.onOpenConsoleWindow = {
        openCallbackInvokedCount += 1
    }

    let hostPort = ListeningPort(port: 3000, pid: 4821, processName: "python3", tier: .workspaceOwned)
    store.setConsoleWindowOpen(true)
    store.consoleTab = .other
    store.openConsole(for: hostPort)

    #expect(openCallbackInvokedCount == 1)
    #expect(store.consoleTab == .dev)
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

    // Deep-link to Compose DB service port routes to .databases and .container target
    let composePort = ListeningPort(
        id: "compose:5432:c-db-1:postgres",
        port: 5432,
        pid: 0,
        processName: "postgres (compose)",
        tier: .workspaceOwned,
        source: .composeService,
        composeProjectName: "my-saas",
        composeServiceName: "postgres",
        containerImageName: "postgres:16-alpine",
        isRestartable: false
    )
    store.openConsole(for: composePort)
    #expect(openCallbackInvokedCount == 2)
    #expect(store.consoleTab == .databases)
    #expect(store.selectedConsoleTarget == .container(containerID: "c-db-1", projectName: "my-saas", serviceName: "postgres"))

    // Deep-link to standalone 3-part DB container port resolves target and routes to .databases
    let standaloneMinioPort = ListeningPort(
        id: "compose:9000:c-minio-1",
        port: 9000,
        pid: 0,
        processName: "storage (container)",
        tier: .unattachedDev,
        source: .composeService,
        composeServiceName: "storage",
        containerImageName: "minio/minio:latest",
        isRestartable: false
    )
    await store.applyComposeSnapshot(
        stacks: [],
        ports: [standaloneMinioPort],
        standaloneContainers: [
            ConsoleSidebarContainerItem(
                containerID: "c-minio-1",
                projectName: "Standalone",
                serviceName: "storage",
                imageName: "minio/minio:latest",
                state: "running",
                publishedPorts: [9000],
                workingDirectory: ""
            )
        ],
        daemonOnline: true
    )
    store.openConsole(for: standaloneMinioPort)
    #expect(store.consoleTab == .databases)
    #expect(store.selectedConsoleTarget == .container(containerID: "c-minio-1", projectName: "Standalone", serviceName: "storage"))

    // Deep-link to non-DB Compose service port routes to .docker
    let nginxPort = ListeningPort(
        id: "compose:8080:c-web-1:nginx",
        port: 8080,
        pid: 0,
        processName: "nginx (compose)",
        tier: .workspaceOwned,
        source: .composeService,
        composeProjectName: "my-saas",
        composeServiceName: "nginx",
        containerImageName: "nginx:alpine",
        isRestartable: false
    )
    store.openConsole(for: nginxPort)
    #expect(store.consoleTab == .docker)
    #expect(store.selectedConsoleTarget == .container(containerID: "c-web-1", projectName: "my-saas", serviceName: "nginx"))

    // Deep-link to Other app port switches Console tab to .other
    let otherPort = ListeningPort(
        port: 44950,
        pid: 5100,
        processName: "Figma",
        executablePath: "/Applications/Figma.app/Contents/MacOS/Figma",
        tier: .systemNoise
    )
    store.openConsole(for: otherPort)
    #expect(openCallbackInvokedCount == 5)
    #expect(store.consoleTab == .other)
    #expect(store.selectedConsoleTarget == .hostProcess(pid: 5100))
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
    #expect(store.selectedConsoleItems == [.hostProcess(pid: 9200)])
}

@MainActor
@Test func runtimeStoreIgnoreConsoleItemsFiltersLayoutAndSyncsMultiSelection() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-ignore-console-\(UUID().uuidString)", isDirectory: true)
    let projectDir = tempBase.appendingPathComponent("my-saas", isDirectory: true)
    try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let canonicalProject = CanonicalPath.resolve(projectDir.path)
    let probe = SpyConsolePortProbe()
    let webProc = RawProcessInfo(
        pid: 1001,
        ppid: 1,
        pgid: 1001,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: canonicalProject,
        commandLine: "pnpm dev"
    )
    let workerProc = RawProcessInfo(
        pid: 1002,
        ppid: 1,
        pgid: 1002,
        uid: 501,
        name: "python3",
        executablePath: "/usr/bin/python3",
        workingDirectory: canonicalProject,
        commandLine: "python3 worker.py"
    )
    let finderProc = RawProcessInfo(
        pid: 1003,
        ppid: 1,
        pgid: 1003,
        uid: 501,
        name: "Finder",
        executablePath: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"
    )

    probe.listenerSamples = [
        RawPortSample(port: 3000, process: webProc, cpuPercent: 4.0),
        RawPortSample(port: 8000, process: workerProc, cpuPercent: 2.0)
    ]
    probe.allProcessSamples = [
        RawProcessSample(process: webProc, cpuPercent: 4.0),
        RawProcessSample(process: workerProc, cpuPercent: 2.0),
        RawProcessSample(process: finderProc, cpuPercent: 1.0)
    ]

    let prefsURL = tempBase.appendingPathComponent("prefs.json")
    let prefsStore = PreferencesStore(jsonFileURL: prefsURL)
    let store = RuntimeStore(
        preferencesStore: prefsStore,
        portProbe: probe,
        currentUIDProvider: { 501 }
    )
    store.setConsoleWindowOpen(true)
    await store.applyComposeSnapshot(
        stacks: [
            ComposeStack(
                projectName: "saas",
                workingDirectory: canonicalProject,
                status: .running,
                services: [
                    ComposeServiceInstance(containerID: "c-pg", serviceName: "postgres", state: "running", publishedPorts: [5432]),
                    ComposeServiceInstance(containerID: "c-redis", serviceName: "redis", state: "running", publishedPorts: [6379])
                ]
            )
        ],
        ports: [],
        daemonOnline: true
    )

    // 1. Multi-selection clears selectedConsoleTarget; single selection syncs it
    store.selectedConsoleItems = [.hostProcess(pid: 1001)]
    #expect(store.selectedConsoleTarget == .hostProcess(pid: 1001))

    store.selectedConsoleItems = [.hostProcess(pid: 1001), .hostProcess(pid: 1002)]
    #expect(store.selectedConsoleTarget == nil)

    // 2. Ignore host process & container -> persisted and hidden from consoleRuntimeLayout
    store.ignoreConsoleItems([
        .hostProcess(pid: 1002),
        .container(containerID: "c-redis", projectName: "saas", serviceName: "redis")
    ])
    #expect(store.ignoredProcessRules.count == 2)
    #expect(store.selectedConsoleItems == [.hostProcess(pid: 1001)])

    // Deduplication: ignoring same items again does not create duplicate rules
    store.ignoreConsoleItems([.hostProcess(pid: 1002)])
    #expect(store.ignoredProcessRules.count == 2)

    let devLayoutFiltered = store.consoleRuntimeLayout
    let projectPIDsFiltered = devLayoutFiltered.projects.flatMap { $0.processes.map(\.pid) }
    #expect(projectPIDsFiltered.contains(1001))
    #expect(!projectPIDsFiltered.contains(1002))

    store.consoleTab = .databases
    let dbLayoutFiltered = store.consoleRuntimeLayout
    let projectContainersFiltered = dbLayoutFiltered.projects.flatMap { $0.containers.map(\.containerID) }
    #expect(projectContainersFiltered == ["c-pg"])

    // 3. showIgnoredConsoleItems = true reveals ignored items
    store.showIgnoredConsoleItems = true
    let dbLayoutRevealed = store.consoleRuntimeLayout
    let projectContainersRevealed = dbLayoutRevealed.projects.flatMap { $0.containers.map(\.containerID) }
    #expect(Set(projectContainersRevealed) == Set(["c-pg", "c-redis"]))

    store.consoleTab = .dev
    let devLayoutRevealed = store.consoleRuntimeLayout
    let projectPIDsRevealed = devLayoutRevealed.projects.flatMap { $0.processes.map(\.pid) }
    #expect(projectPIDsRevealed.contains(1002))

    // 4. unignoreRule(id:) & clearAllIgnoredRules()
    store.showIgnoredConsoleItems = false
    let containerRule = try #require(store.ignoredProcessRules.first { $0.isContainer })
    store.unignoreRule(id: containerRule.id)
    #expect(store.ignoredProcessRules.count == 1)
    store.consoleTab = .databases
    #expect(Set(store.consoleRuntimeLayout.projects.flatMap { $0.containers.map(\.containerID) }) == Set(["c-pg", "c-redis"]))

    store.clearAllIgnoredRules()
    #expect(store.ignoredProcessRules.isEmpty)
    store.consoleTab = .dev
    #expect(store.consoleRuntimeLayout.projects.flatMap { $0.processes.map(\.pid) }.contains(1002))

    // 5. Stopped saved process selection clears selectedConsoleTarget while keeping selectedConsoleItems
    let stoppedProc = SavedProjectProcess(name: "docs", command: "npm run docs", workingDirectory: canonicalProject, port: 4321)
    let savedProj = store.createSavedProject(name: "Docs", processes: [stoppedProc])
    store.consoleTab = .other
    store.openConsole(forSavedProcess: stoppedProc)
    #expect(store.consoleTab == .dev)
    #expect(store.selectedConsoleItems == [.savedProcess(projectID: savedProj.id, processID: stoppedProc.id)])
    #expect(store.selectedConsoleTarget == nil)
    #expect(store.selectedSavedProcessState?.state.process.id == stoppedProc.id)
}

@MainActor
@Test func runtimeStoreSelectConsoleGroupAndSelectionState() {
    let store = RuntimeStore(preferencesStore: InMemoryConsolePrefsStore())

    let procA1 = SystemProcess(pid: 101, ppid: 1, pgid: 101, uid: 501, name: "node")
    let procA2 = SystemProcess(pid: 102, ppid: 1, pgid: 102, uid: 501, name: "vite")
    let containerA = ConsoleSidebarContainerItem(
        containerID: "c-db",
        projectName: "alpha",
        serviceName: "db",
        state: "running",
        publishedPorts: [5432],
        workingDirectory: "/tmp/alpha"
    )
    let groupA = RuntimeGroup(
        id: .project(folderPath: "/tmp/alpha"),
        kind: .project,
        title: "alpha",
        processes: [procA1, procA2],
        containers: [containerA]
    )
    let expectedA: Set<ConsoleSidebarItem> = [
        .hostProcess(pid: 101),
        .hostProcess(pid: 102),
        .container(containerID: "c-db", projectName: "alpha", serviceName: "db")
    ]

    let procB1 = SystemProcess(pid: 201, ppid: 1, pgid: 201, uid: 501, name: "Google Chrome")
    let procB2 = SystemProcess(pid: 202, ppid: 201, pgid: 201, uid: 501, name: "Google Chrome Helper")
    let groupB = RuntimeGroup(
        id: .app(bundlePath: "/Applications/Google Chrome.app"),
        kind: .app,
        title: "Google Chrome",
        processes: [procB1, procB2]
    )
    let expectedB: Set<ConsoleSidebarItem> = [
        .hostProcess(pid: 201),
        .hostProcess(pid: 202)
    ]

    let emptyGroup = RuntimeGroup(
        id: .project(folderPath: "/tmp/empty"),
        kind: .project,
        title: "empty"
    )

    // Initial state: .none
    #expect(store.consoleGroupSelectionState(groupA) == .none)
    #expect(store.consoleGroupSelectionState(groupB) == .none)
    #expect(store.consoleGroupSelectionState(emptyGroup) == .none)

    // Partial selection state
    store.selectedConsoleItems = [.hostProcess(pid: 101)]
    #expect(store.consoleGroupSelectionState(groupA) == .partial)
    #expect(store.consoleGroupSelectionState(groupB) == .none)
    #expect(store.selectedConsoleTarget == .hostProcess(pid: 101))

    // Plain select groupB replaces selection with groupB items and clears single target
    store.selectConsoleGroup(groupB)
    #expect(store.selectedConsoleItems == expectedB)
    #expect(store.consoleGroupSelectionState(groupB) == .all)
    #expect(store.consoleGroupSelectionState(groupA) == .none)
    #expect(store.selectedConsoleTarget == nil)

    // Empty group is a no-op (preserves existing selection)
    store.selectConsoleGroup(emptyGroup)
    #expect(store.selectedConsoleItems == expectedB)
    store.selectConsoleGroup(emptyGroup, additive: true)
    #expect(store.selectedConsoleItems == expectedB)
    #expect(store.consoleGroupSelectionState(emptyGroup) == .none)

    // Additive select on partial groupA unions all of groupA with groupB
    store.selectedConsoleItems.insert(.hostProcess(pid: 101))
    #expect(store.consoleGroupSelectionState(groupA) == .partial)
    store.selectConsoleGroup(groupA, additive: true)
    #expect(store.selectedConsoleItems == expectedA.union(expectedB))
    #expect(store.consoleGroupSelectionState(groupA) == .all)
    #expect(store.consoleGroupSelectionState(groupB) == .all)

    // Additive Cmd-toggle on fully-selected groupA removes groupA items while keeping groupB
    store.selectConsoleGroup(groupA, additive: true)
    #expect(store.selectedConsoleItems == expectedB)
    #expect(store.consoleGroupSelectionState(groupA) == .none)
    #expect(store.consoleGroupSelectionState(groupB) == .all)

    // Plain click on groupA replaces groupB with groupA
    store.selectConsoleGroup(groupA, additive: false)
    #expect(store.selectedConsoleItems == expectedA)
    #expect(store.consoleGroupSelectionState(groupA) == .all)
    #expect(store.consoleGroupSelectionState(groupB) == .none)
}

@MainActor
@Test func runtimeStoreMultiTargetStreamingMuteFindModeSelectionCopyAndAIHandoff() async throws {
    let probe = SpyConsolePortProbe()
    probe.allProcessSamples = [
        RawProcessSample(
            process: RawProcessInfo(
                pid: 801,
                ppid: 1,
                pgid: 801,
                uid: 501,
                name: "api-server",
                workingDirectory: "/tmp/api",
                commandLine: "python3 api.py"
            )
        )
    ]
    let unified = MockConsoleUnifiedLogStreamer()
    unified.recentByPID[801] = [
        UnifiedLogEntryPayload(timestamp: Date(timeIntervalSince1970: 1_700_000_001), severity: .info, message: "api boot ok"),
        UnifiedLogEntryPayload(timestamp: Date(timeIntervalSince1970: 1_700_000_002), severity: .error, message: "api timeout on db")
    ]
    let logService = ProcessLogService(
        portProbe: probe,
        unifiedLogStreamer: unified,
        fileTailer: DiskFileLogTailer(),
        flushInterval: 0.01
    )

    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let node = directory.appendingPathComponent("node")
    try "#!/bin/sh\necho 'worker retained line 1'\nprintf 'worker retained timeout 2' >&2\nexit 1\n"
        .write(to: node, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: node.path)
    let savedProc = SavedProjectProcess(
        name: "worker",
        command: node.path,
        workingDirectory: "/tmp",
        port: 4100
    )
    let savedProject = SavedProject(name: "Backend", processes: [savedProc])
    var prefs = AppPreferences()
    prefs.savedProjects = [savedProject]
    prefs.preferredTerminalBundleID = "com.mitchellh.ghostty"

    final class InMemoryPrefs: PreferencesPersisting, @unchecked Sendable {
        var prefs: AppPreferences
        init(_ prefs: AppPreferences) { self.prefs = prefs }
        func load() -> AppPreferences { prefs }
        func save(_ preferences: AppPreferences) throws { prefs = preferences }
    }

    final class SpyLauncher: ExternalToolLaunching, @unchecked Sendable {
        var opened: [(String, String, String?)] = []
        func discoverInstalledTools() -> [ExternalToolApp] {
            [ExternalToolApp(name: "Ghostty", bundleIdentifier: "com.mitchellh.ghostty", appBundlePath: "/Applications/Ghostty.app", kind: .terminal)]
        }
        func openWorkspace(directoryPath: String, with tool: ExternalToolApp, command: String?) throws {
            opened.append((directoryPath, tool.bundleIdentifier, command))
        }
        func revealInFinder(directoryPath: String) throws {}
    }

    let supervisor = ProcessSupervisor(portProbe: probe, shellPathOverride: "/bin/zsh", shellFlag: "-lc")
    let launcher = SpyLauncher()
    let store = RuntimeStore(
        preferencesStore: InMemoryPrefs(prefs),
        portProbe: probe,
        supervisor: supervisor,
        processLogService: logService,
        toolLauncher: launcher,
        currentUIDProvider: { 501 },
        aiCLIDiscoverer: {
            [InstalledAIAgentCLI(cli: .claude, executablePath: "/opt/homebrew/bin/claude")]
        }
    )
    store.processLogsOnly = false

    store.setConsoleWindowOpen(true)
    await store.startSavedProcesses([(projectID: savedProject.id, processID: savedProc.id)])
    for _ in 0..<60 {
        let sups = await supervisor.allSupervisedProcesses()
        if let first = sups.first, first.state == .failed, first.logLines.count >= 2 {
            break
        }
        try await Task.sleep(nanoseconds: 25_000_000)
    }
    await store.refreshNow()

    // Multi-select live host process 801 + stopped saved process with retained logs
    let savedItem = ConsoleSidebarItem.savedProcess(projectID: savedProject.id, processID: savedProc.id)
    let hostItem = ConsoleSidebarItem.hostProcess(pid: 801)
    for item in [savedItem, hostItem, savedItem] {
        store.selectedConsoleItems = [item]
        for _ in 0..<100 {
            if store.logSession.entries.count >= 2 && store.logSession.entries.first?.targetID == item.id { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        if item.id == savedItem.id {
            #expect(store.logSession.entries.map(\.message) == ["worker retained line 1", "worker retained timeout 2"])
        }
    }
    store.selectedConsoleItems = [hostItem, savedItem]

    for _ in 0..<50 {
        if store.logSession.entries.count >= 4 { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }

    let replays = store.replayConstructionCount
    #expect(replays >= 2)
    for _ in 0..<100 { #expect(store.selectedLogTargets.count == 2) }
    #expect(store.replayConstructionCount == replays)
    var stopped = (await supervisor.allSupervisedProcesses())[0]
    stopped.logBuffer = LogRingBuffer(capacity: 2, lines: ["a", "b"])
    let stamp = RuntimeStore.ReplayStamp(stopped)
    stopped.logBuffer.append("c")
    #expect(stamp.count == stopped.logLines.count)
    #expect(stamp != RuntimeStore.ReplayStamp(stopped))
    #expect(store.logSession.entries.count == 4)
    #expect(store.filteredConsoleLogEntries.count == 4)

    // Muting savedItem hides its retained entries without deselecting
    store.toggleMutedLogTarget(savedItem.id)
    #expect(store.isLogTargetMuted(savedItem.id))
    #expect(store.filteredConsoleLogEntries.count == 2)
    #expect(store.filteredConsoleLogEntries.allSatisfy { $0.targetID == "pid:801" })

    // Unmuting restores them
    store.toggleMutedLogTarget(savedItem.id)
    #expect(store.filteredConsoleLogEntries.count == 4)

    // Filter mode vs Find mode
    store.logSearchQuery = "timeout"
    store.logSearchMode = .filter
    #expect(store.filteredConsoleLogEntries.count == 2)

    store.logSearchMode = .find
    #expect(store.filteredConsoleLogEntries.count == 4)

    let firstLoc = store.stepSearchMatch(delta: 0)
    let secondLoc = store.stepSearchMatch(delta: 1)
    #expect(firstLoc != nil)
    #expect(secondLoc != nil)
    #expect(firstLoc != secondLoc)
    let buildCount = store.logSearchBuildCount
    for i in 0..<1000 {
        let next = store.stepSearchMatch(delta: 1)
        #expect(next == (i.isMultiple(of: 2) ? firstLoc : secondLoc))
    }
    #expect(store.logSearchBuildCount == buildCount)
    store.logSearchQuery = "absent phrase"
    #expect(store.stepSearchMatch(delta: -1) == nil)
    store.logSearchQuery = "timeout"

    // Multi-row selection (Click + Shift-click + Cmd-click) & granular copy
    let visible = store.filteredConsoleLogEntries
    store.selectLogEntry(visible[0].sequence)
    store.selectLogEntry(visible[2].sequence, isShiftPressed: true)
    #expect(store.selectedLogEntryIDs == Set(visible[0...2].map(\.sequence)))

    store.selectLogEntry(visible[1].sequence, isCommandPressed: true)
    #expect(!store.selectedLogEntryIDs.contains(visible[1].sequence))
    #expect(store.selectedLogEntryIDs.count == 2)

    let selectedCopy = store.formattedSelectedLogsForClipboard()
    #expect(selectedCopy.components(separatedBy: "\n").count == 2)
    #expect(selectedCopy.contains("[api-server]") || selectedCopy.contains("[worker]"))

    let errorsCopy = store.formattedErrorLogsForClipboard()
    #expect(errorsCopy.contains("api timeout on db"))
    #expect(!errorsCopy.contains("api boot ok"))

    let last1Copy = store.formattedLastLinesForClipboard(count: 1)
    #expect(last1Copy.components(separatedBy: "\n").count == 1)

    let rawCopy = store.formattedRawMessagesForClipboard()
    #expect(rawCopy.components(separatedBy: "\n").count == 4)
    #expect(!rawCopy.contains("[Error]"))

    // Structured toggle
    store.toggleExpandedStructuredLogEntry(visible[0].sequence)
    #expect(store.expandedStructuredLogEntryIDs.contains(visible[0].sequence))
    store.toggleExpandedStructuredLogEntry(visible[0].sequence)
    #expect(!store.expandedStructuredLogEntryIDs.contains(visible[0].sequence))

    // AI copy & launch
    var copiedAI = ""
    let markdown = store.copyLogsForAI(clipboardWriter: { copiedAI = $0 })
    #expect(copiedAI == markdown)
    #expect(markdown.contains("# Devsport Log Context"))
    #expect(markdown.contains("Selected Rows (2)"))

    let launchResult = store.launchAIAgent(
        InstalledAIAgentCLI(cli: .claude, executablePath: "/opt/homebrew/bin/claude"),
        clipboardWriter: { _ in }
    )
    if case let .launched(cli, terminalName, filePath) = launchResult {
        #expect(cli == .claude)
        #expect(terminalName == "Ghostty")
        #expect(FileManager.default.fileExists(atPath: filePath))
        try? FileManager.default.removeItem(atPath: filePath)
    } else {
        Issue.record("Expected AI launch to succeed, got \(launchResult)")
    }
    #expect(launcher.opened.count == 1)
    #expect(store.aiExportStatusMessage?.contains("Claude Code") == true)
}

@MainActor
@Test func runtimeStoreConsoleFirstSeenOrderingRemainsStableAcrossCPUSwapsAndRestarts() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-first-seen-\(UUID().uuidString)", isDirectory: true)
    let projectDir = tempBase.appendingPathComponent("my-app", isDirectory: true)
    try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let canonicalProject = CanonicalPath.resolve(projectDir.path)
    let probe = SpyConsolePortProbe()

    let procA = RawProcessInfo(
        pid: 1001,
        ppid: 1,
        pgid: 1001,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: canonicalProject,
        commandLine: "node api.js",
        memoryBytes: 200_000_000
    )
    let procB = RawProcessInfo(
        pid: 1002,
        ppid: 1,
        pgid: 1002,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: canonicalProject,
        commandLine: "node web.js",
        memoryBytes: 100_000_000
    )
    let procC = RawProcessInfo(
        pid: 1000,
        ppid: 1,
        pgid: 1000,
        uid: 501,
        name: "python3",
        executablePath: "/usr/bin/python3",
        workingDirectory: canonicalProject,
        commandLine: "python3 worker.py",
        memoryBytes: 300_000_000
    )

    probe.listenerSamples = [
        RawPortSample(port: 3001, process: procA, cpuPercent: 10.0),
        RawPortSample(port: 3002, process: procB, cpuPercent: 2.0)
    ]
    probe.allProcessSamples = [
        RawProcessSample(process: procA, cpuPercent: 10.0),
        RawProcessSample(process: procB, cpuPercent: 2.0)
    ]

    let store = RuntimeStore(
        preferencesStore: InMemoryConsolePrefsStore(),
        portProbe: probe,
        currentUIDProvider: { 501 }
    )
    #expect(store.consoleSortOrder == .firstSeen)
    store.setConsoleWindowOpen(true)
    await store.refreshNow()

    #expect(store.consoleRuntimeLayout.projects.first?.processes.map(\.pid) == [1001, 1002])

    // Poll 2: CPU and memory swap so procB has much higher CPU and memory than procA
    let procAUpdated = RawProcessInfo(
        pid: 1001,
        ppid: 1,
        pgid: 1001,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: canonicalProject,
        commandLine: "node api.js",
        memoryBytes: 50_000_000
    )
    let procBUpdated = RawProcessInfo(
        pid: 1002,
        ppid: 1,
        pgid: 1002,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: canonicalProject,
        commandLine: "node web.js",
        memoryBytes: 400_000_000
    )
    probe.listenerSamples = [
        RawPortSample(port: 3001, process: procAUpdated, cpuPercent: 1.0),
        RawPortSample(port: 3002, process: procBUpdated, cpuPercent: 25.0)
    ]
    probe.allProcessSamples = [
        RawProcessSample(process: procAUpdated, cpuPercent: 1.0),
        RawProcessSample(process: procBUpdated, cpuPercent: 25.0)
    ]
    await store.refreshNow()
    #expect(store.consoleRuntimeLayout.projects.first?.processes.map(\.pid) == [1001, 1002])

    // Poll 3: procC (even with smaller PID 1000) appears later -> appended at the end
    probe.listenerSamples.append(RawPortSample(port: 3003, process: procC, cpuPercent: 50.0))
    probe.allProcessSamples.append(RawProcessSample(process: procC, cpuPercent: 50.0))
    await store.refreshNow()
    #expect(store.consoleRuntimeLayout.projects.first?.processes.map(\.pid) == [1001, 1002, 1000])

    // Poll 4: procA (PID 1001) exits
    probe.listenerSamples = [
        RawPortSample(port: 3002, process: procBUpdated, cpuPercent: 25.0),
        RawPortSample(port: 3003, process: procC, cpuPercent: 50.0)
    ]
    probe.allProcessSamples = [
        RawProcessSample(process: procBUpdated, cpuPercent: 25.0),
        RawProcessSample(process: procC, cpuPercent: 50.0)
    ]
    await store.refreshNow()
    #expect(store.consoleRuntimeLayout.projects.first?.processes.map(\.pid) == [1002, 1000])

    // Poll 5: PID 1001 reappears -> gets a new appearance order at the end
    probe.listenerSamples.append(RawPortSample(port: 3001, process: procAUpdated, cpuPercent: 1.0))
    probe.allProcessSamples.append(RawProcessSample(process: procAUpdated, cpuPercent: 1.0))
    await store.refreshNow()
    #expect(store.consoleRuntimeLayout.projects.first?.processes.map(\.pid) == [1002, 1000, 1001])
}

@MainActor
@Test func runtimeStoreProcessLogsOnlyFiltersAppleSubsystemsInFallbackModeAndHidesUnifiedWhenDirectSourcePresent() async throws {
    let probe = SpyConsolePortProbe()
    let proc = RawProcessInfo(
        pid: 4921,
        ppid: 1,
        pgid: 4921,
        uid: 501,
        name: "python3",
        executablePath: "/opt/homebrew/bin/python3",
        workingDirectory: "/tmp",
        commandLine: "python3 server.py"
    )
    probe.listenerSamples = [RawPortSample(port: 3000, process: proc)]
    probe.openFilesByPID[4921] = [
        ProcessOpenFile(fd: 1, kind: .characterDevice, path: "/dev/ttys004")
    ]

    let unified = MockConsoleUnifiedLogStreamer()
    unified.recentByPID[4921] = [
        UnifiedLogEntryPayload(timestamp: Date(), severity: .info, subsystem: "com.apple.network", message: "nw_socket_handle"),
        UnifiedLogEntryPayload(timestamp: Date(), severity: .info, subsystem: "app.python3", message: "listening on 3000"),
        UnifiedLogEntryPayload(timestamp: Date(), severity: .default, subsystem: nil, message: "console.log hello")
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
    #expect(store.processLogsOnly == true)

    store.setConsoleWindowOpen(true)
    store.openConsole(for: ListeningPort(port: 3000, pid: 4921, processName: "python3", tier: .workspaceOwned))

    for _ in 0..<40 {
        if store.logSession.entries.count >= 3 { break }
        try await Task.sleep(nanoseconds: 20_000_000)
    }

    // Fallback mode (only unifiedLog active): com.apple.* filtered out, non-Apple/nil subsystems kept
    let filteredFallback = store.filteredConsoleLogEntries
    #expect(filteredFallback.map(\.message) == ["listening on 3000", "console.log hello"])

    // When processLogsOnly is turned off, com.apple.* entries become visible too
    store.processLogsOnly = false
    #expect(store.filteredConsoleLogEntries.count == 3)

    // Node accepts a separate FD 1 file even when direct output is unavailable elsewhere.
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-store-direct-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let logFile = tempDir.appendingPathComponent("app.log")
    try "direct-file-log\n".write(to: logFile, atomically: true, encoding: .utf8)

    let proc2 = RawProcessInfo(
        pid: 4922,
        ppid: 1,
        pgid: 4922,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: tempDir.path,
        commandLine: "node worker.js"
    )
    probe.listenerSamples = [RawPortSample(port: 3001, process: proc2)]
    probe.openFilesByPID[4922] = [
        ProcessOpenFile(fd: 1, kind: .regularFile, path: logFile.path)
    ]
    unified.recentByPID[4922] = [
        UnifiedLogEntryPayload(timestamp: Date(), severity: .info, subsystem: "app.node", message: "unified-entry")
    ]

    store.processLogsOnly = true
    store.openConsole(for: ListeningPort(port: 3001, pid: 4922, processName: "node", tier: .workspaceOwned))

    for _ in 0..<40 {
        if store.logSession.entries.contains(where: { $0.message == "direct-file-log" }) { break }
        try await Task.sleep(nanoseconds: 20_000_000)
    }

    let filteredDirect = store.filteredConsoleLogEntries
    #expect(filteredDirect.contains(where: { $0.message == "direct-file-log" }))
    #expect(!filteredDirect.contains(where: { $0.source == .unifiedLog }))
    #expect(store.logSession.targets.first?.stdoutOnly == true)
    #expect(!unified.hasContinuation(forPID: 4922))
}

@MainActor
@Test func overlappingConsoleRefreshesUseLatestScopeAndAwaitPublication() async throws {
    let probe = SpyConsolePortProbe()
    let store = RuntimeStore(preferencesStore: InMemoryConsolePrefsStore(), portProbe: probe)
    store.setConsoleWindowOpen(true)
    let gate = probe.delayNextInventory()
    let first = Task { await store.refreshNow() }
    try await probe.waitForScan(1)
    var completed = 0
    let requests = (0..<8).map { _ in
        Task { @MainActor in
            await store.refreshNow()
            #expect(store.refreshCount == 2)
            completed += 1
        }
    }
    try await Task.sleep(for: .milliseconds(30))
    #expect(probe.scanListenersCallCount == 1)
    #expect(completed == 0)
    store.setConsoleWindowOpen(false)
    gate.signal()
    await first.value
    for request in requests { await request.value }
    #expect(completed == 8)
    #expect(probe.scanListenersCallCount == 2)
    #expect(probe.scanAllProcessesCallCount == 1)
    #expect(store.currentPollInterval == store.closedPollInterval)
}

@MainActor
@Test func pendingInventoryPreservesCurrentSidebarIntent() async throws {
    let probe = SpyConsolePortProbe()
    let node = RawProcessInfo(pid: 100, ppid: 1, pgid: 100, uid: 501, name: "node")
    let other = RawProcessInfo(pid: 101, ppid: 1, pgid: 101, uid: 501, name: "Figma",
                               executablePath: "/Applications/Figma.app/Contents/MacOS/Figma")
    probe.listenerSamples = [RawPortSample(port: 3000, process: node), RawPortSample(port: 44950, process: other)]
    probe.allProcessSamples = [RawProcessSample(process: node), RawProcessSample(process: other)]
    let logs = ProcessLogService(portProbe: probe, unifiedLogStreamer: MockConsoleUnifiedLogStreamer())
    let store = RuntimeStore(preferencesStore: InMemoryConsolePrefsStore(), portProbe: probe, processLogService: logs)
    store.setConsoleWindowOpen(true)
    let first = probe.delayNextInventory()
    let opening = Task { await store.refreshNow() }
    try await probe.waitForScan(1)
    store.consoleSearchQuery = "node"
    #expect(store.selectedConsoleItems.isEmpty)
    first.signal()
    await opening.value
    #expect(store.filteredConsoleProcesses.map(\.pid) == [100])
    let next = probe.delayNextInventory()
    let refreshing = Task { await store.refreshNow() }
    try await probe.waitForScan(2)
    store.consoleSearchQuery = "figma"
    store.consoleTab = .other
    #expect(store.filteredConsoleProcesses.map(\.pid) == [101])
    var displayed = false
    store.onOpenConsoleWindow = {
        displayed = true
        #expect(store.selectedConsoleTarget == .hostProcess(pid: 101))
        #expect(store.consoleTab == .other)
        #expect(store.consoleDetailTab == .logs)
    }
    store.openConsole(for: .hostProcess(pid: 101))
    #expect(displayed)
    store.onOpenConsoleWindow = nil
    next.signal()
    await refreshing.value
    #expect(store.consoleSearchQuery == "figma")
    #expect(store.consoleTab == .other)
    #expect(store.selectedConsoleTarget == .hostProcess(pid: 101))
    store.setConsoleWindowOpen(false)
}

@MainActor
@Test func rapidReopenIgnoresOldInventoryAndLateHostOutput() async throws {
    let probe = SpyConsolePortProbe()
    let unified = MockConsoleUnifiedLogStreamer()
    let logs = ProcessLogService(portProbe: probe, unifiedLogStreamer: unified, dockerRunner: StubOfflineDockerRunner())
    let store = RuntimeStore(preferencesStore: InMemoryConsolePrefsStore(), portProbe: probe, processLogService: logs)
    let host = RawProcessInfo(pid: 1234, ppid: 1, pgid: 1234, uid: 501, name: "python3")
    await store.applyComposeSnapshot(stacks: [
        ComposeStack(projectName: "demo", workingDirectory: "/tmp", status: .running,
                     services: [ComposeServiceInstance(containerID: "db", serviceName: "db", state: "running", publishedPorts: [])])
    ], ports: [], daemonOnline: true)
    probe.listenerSamples = [RawPortSample(port: 3000, process: host)]
    probe.allProcessSamples = [RawProcessSample(process: host)]
    store.setConsoleWindowOpen(true)
    store.selectConsoleTarget(.hostProcess(pid: 1234))
    let gate = probe.delayNextInventory()
    let opening = Task { await store.refreshNow() }
    try await probe.waitForScan(1)
    for _ in 0..<100 where !unified.hasContinuation(forPID: 1234) { try await Task.sleep(for: .milliseconds(5)) }
    #expect(unified.hasContinuation(forPID: 1234))
    store.setConsoleWindowOpen(false)
    let docker = ConsoleTarget.container(containerID: "db", projectName: "demo", serviceName: "db")
    var displayed = false
    store.onOpenConsoleWindow = {
        displayed = true
        #expect(store.selectedConsoleTarget == docker)
        #expect(store.consoleTab == .databases)
        #expect(store.consoleDetailTab == .logs)
        #expect(store.filteredConsoleLogEntries.isEmpty)
    }
    store.openConsole(for: docker)
    #expect(displayed)
    store.onOpenConsoleWindow = nil
    store.setConsoleWindowOpen(true)
    unified.emit(.entry(UnifiedLogEntryPayload(timestamp: Date(), severity: .info, message: "late host")), forPID: 1234)
    gate.signal()
    await opening.value
    for _ in 0..<100 where store.logSession.target != docker { try await Task.sleep(for: .milliseconds(5)) }
    #expect(store.consoleTab == .databases)
    #expect(store.selectedConsoleTarget == docker)
    #expect(store.logSession.target == docker)
    #expect(store.logSession.entries.isEmpty)
    #expect(store.allProcesses.isEmpty)
    #expect(store.hostPorts.map(\.port) == [3000])
    store.setConsoleWindowOpen(false)
}

@MainActor
@Test func latestProjectionCatchesUpPreservesActiveAndRejectsClearedResults() async throws {
    let probe = SpyConsolePortProbe()
    let unified = MockConsoleUnifiedLogStreamer()
    func event(_ i: Int) -> UnifiedLogEntryPayload {
        UnifiedLogEntryPayload(timestamp: Date(), severity: .info, message: "record \(i) γ")
    }
    unified.recentByPID[4821] = (1...500).map(event)
    let service = ProcessLogService(portProbe: probe, unifiedLogStreamer: unified, maxEntries: 500, flushInterval: 0.005)
    let store = RuntimeStore(preferencesStore: InMemoryConsolePrefsStore(), portProbe: probe,
                             processLogService: service, currentUIDProvider: { 501 })
    store.processLogsOnly = false
    store.setConsoleWindowOpen(true)
    store.selectConsoleTarget(.hostProcess(pid: 4821))
    for _ in 0..<200 {
        if store.logSession.entryCount == 500 && unified.hasContinuation(forPID: 4821) { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    store.logSearchMode = .find
    store.logSearchQuery = "record"
    await Task.yield()
    store.logSearchQuery = "absent"
    store.logSearchQuery = "Γ"
    for _ in 0..<200 where store.isLogSearchPending { try await Task.sleep(for: .milliseconds(5)) }
    #expect(store.displayedLogQuery == "Γ")
    #expect(store.displayedLogIndex.totalCount == 500)
    store.activeSearchMatchIndex = 300
    for i in 501...600 {
        unified.emit(.entry(event(i)), forPID: 4821)
        if i.isMultiple(of: 10) { try await Task.sleep(for: .milliseconds(7)) }
    }
    for _ in 0..<200 {
        if store.displayedLogEntries.last?.sequence == 600 { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.displayedLogEntries.last?.sequence == 600)
    #expect(store.activeSearchMatchIndex == 200)
    store.activeSearchMatchIndex = 0
    for i in 601...610 { unified.emit(.entry(event(i)), forPID: 4821) }
    for _ in 0..<200 {
        if store.displayedLogEntries.last?.sequence == 610 { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.displayedLogIndex.activeLocation(at: store.activeSearchMatchIndex)?.entrySequence == 111)
    store.logSearchQuery = "record"
    store.clearConsoleLogs()
    try await Task.sleep(for: .milliseconds(50))
    #expect(store.displayedLogEntries.isEmpty)
    #expect(store.displayedLogIndex.totalCount == 0)
    store.setConsoleWindowOpen(false)
}

@MainActor
@Test func runtimeStoreConsoleNotesSurviveLogLifecycle() async throws {
    let probe = SpyConsolePortProbe()
    let unified = MockConsoleUnifiedLogStreamer()
    let structured = #"request payload={"nested":"{\"city\":\"Hanoi\"}","sql":"SELECT id FROM users WHERE active = true"}"#
    let start = Date(timeIntervalSince1970: 1_700_000_000)
    func event(_ offset: TimeInterval, _ message: String) -> UnifiedLogEntryPayload {
        UnifiedLogEntryPayload(
            timestamp: start.addingTimeInterval(offset),
            severity: .info,
            subsystem: "test.subsystem",
            message: message
        )
    }
    unified.recentByPID[4821] = [event(2, structured), event(1, "first message"), event(3, "last message")]
    unified.recentByPID[4822] = [event(1, "another target")]
    let service = ProcessLogService(portProbe: probe, unifiedLogStreamer: unified, maxEntries: 3, flushInterval: 0.005)
    let store = RuntimeStore(
        preferencesStore: InMemoryConsolePrefsStore(),
        portProbe: probe,
        processLogService: service,
        dateProvider: { start }
    )
    store.processLogsOnly = false
    store.setConsoleWindowOpen(true)
    defer { store.setConsoleWindowOpen(false) }
    store.openConsole(for: .hostProcess(pid: 4821))

    func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(condition())
    }

    try await waitUntil { store.displayedLogEntries.count == 3 && unified.hasContinuation(forPID: 4821) }
    let structuredRow = try #require(store.displayedLogEntries.first { $0.message == structured })
    store.isLogTailPaused = true
    let expectedFirstLine = store.formatLogEntryForNotes(structuredRow)
    store.sendLogEntriesToNotes(entrySequenceOverride: structuredRow.sequence)
    let edited = try #require(store.documents.snapshot.first)
    #expect(edited.message == expectedFirstLine)
    #expect(store.consoleDetailTab == .notes)
    #expect(store.isLogTailPaused)
    for i in 4...7 { unified.emit(.entry(event(Double(i), "rollover \(i)")), forPID: 4821) }
    try await waitUntil { store.logSession.entries.last?.message == "rollover 7" }
    #expect(!store.logSession.entries.contains(structuredRow))
    #expect(store.documents.snapshot.contains(edited))
    let previousEpoch = store.logSession.clearEpoch
    store.clearConsoleLogs()
    try await waitUntil { store.logSession.clearEpoch != previousEpoch }
    #expect(store.documents.snapshot.contains(edited))
    store.consoleDetailTab = .logs
    store.isLogTailPaused = false
    unified.emit(.entry(event(8, "after Clear")), forPID: 4821)
    try await waitUntil { store.displayedLogEntries.last?.message == "after Clear" }
    let afterClearRow = try #require(store.displayedLogEntries.last)
    let expectedSecondLine = store.formatLogEntryForNotes(afterClearRow)
    store.sendLogEntryWithContextToNotes(entrySequence: afterClearRow.sequence)
    #expect(store.documents.text == expectedFirstLine + "\n\n" + expectedSecondLine)
    store.openConsole(for: .hostProcess(pid: 4822))
    #expect(store.consoleDetailTab == .logs)
    try await waitUntil { store.displayedLogEntries.last?.message == "another target" }
    #expect(store.documents.text == expectedFirstLine + "\n\n" + expectedSecondLine)
    store.documents.clearAll()
    #expect(store.documents.text.isEmpty)
    #expect(store.displayedLogEntries.last?.message == "another target")
}

@MainActor
@Test func runtimeStoreRelaunchCandidateUsesCachedSnapshotWithoutInspectProcessSyscalls() async throws {
    let probe = SpyConsolePortProbe()
    let parentProc = RawProcessInfo(
        pid: 8100,
        ppid: 1,
        pgid: 8100,
        uid: 501,
        name: "npm",
        executablePath: "/usr/local/bin/npm",
        workingDirectory: "/tmp/relaunch-app",
        commandLine: "npm run dev"
    )
    let childProc = RawProcessInfo(
        pid: 8101,
        ppid: 8100,
        pgid: 8100,
        uid: 501,
        name: "node",
        executablePath: "/usr/local/bin/node",
        workingDirectory: "/tmp/relaunch-app",
        commandLine: "node server.js"
    )
    probe.allProcessSamples = [
        RawProcessSample(process: parentProc, cpuPercent: 0.2),
        RawProcessSample(process: childProc, cpuPercent: 1.5)
    ]

    let store = RuntimeStore(
        preferencesStore: InMemoryConsolePrefsStore(),
        portProbe: probe,
        processLogService: ProcessLogService(portProbe: SpyConsolePortProbe()),
        currentUIDProvider: { 501 }
    )
    store.setConsoleWindowOpen(true)
    await store.refreshNow()

    store.selectedConsoleTarget = .hostProcess(pid: 8101)
    let callsBefore = probe.inspectProcessCallCount
    let candidate = try #require(store.relaunchCandidateForSelectedProcess)

    #expect(candidate.command == "npm run dev")
    #expect(candidate.workingDirectory == "/tmp/relaunch-app")
    #expect(probe.inspectProcessCallCount == callsBefore)
}

@MainActor
@Test func runtimeStoreConsoleAIAgentsTabFilteringAndDeepLinkRouting() async throws {
    let probe = SpyConsolePortProbe()
    let codexProc = RawProcessInfo(
        pid: 6101,
        ppid: 1,
        pgid: 6101,
        uid: 501,
        name: "codex",
        executablePath: "/opt/homebrew/bin/codex",
        workingDirectory: "/Users/dev/web",
        commandLine: "codex --port 4310",
        memoryBytes: 250_000_000
    )
    let claudeHelperProc = RawProcessInfo(
        pid: 6102,
        ppid: 1,
        pgid: 6102,
        uid: 501,
        name: "disclaimer",
        executablePath: "/Applications/Claude.app/Contents/Helpers/disclaimer",
        workingDirectory: "/Users/dev/web",
        commandLine: "/Applications/Claude.app/Contents/Helpers/disclaimer --pgroup -- \"/Users/dev/Library/Application Support/Claude/claude-code/2.1.0/claude\"",
        memoryBytes: 180_000_000
    )
    let claudeCloneDevProc = RawProcessInfo(
        pid: 6103,
        ppid: 1,
        pgid: 6103,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/claude-clone",
        commandLine: "node /Users/dev/claude-clone/server.js",
        memoryBytes: 140_000_000
    )
    let postgresProc = RawProcessInfo(
        pid: 6104,
        ppid: 1,
        pgid: 6104,
        uid: 501,
        name: "postgres",
        executablePath: "/opt/homebrew/bin/postgres",
        workingDirectory: "/opt/homebrew/var/postgres",
        memoryBytes: 120_000_000
    )
    let figmaProc = RawProcessInfo(
        pid: 6105,
        ppid: 1,
        pgid: 6105,
        uid: 501,
        name: "Figma",
        executablePath: "/Applications/Figma.app/Contents/MacOS/Figma",
        workingDirectory: "/",
        memoryBytes: 400_000_000
    )
    probe.listenerSamples = [
        RawPortSample(port: 4310, process: codexProc, cpuPercent: 3.0),
        RawPortSample(port: 62680, process: claudeHelperProc, cpuPercent: 2.0),
        RawPortSample(port: 3000, process: claudeCloneDevProc, cpuPercent: 1.5),
        RawPortSample(port: 5432, process: postgresProc, cpuPercent: 1.0),
        RawPortSample(port: 44950, process: figmaProc, cpuPercent: 1.0)
    ]
    probe.allProcessSamples = probe.listenerSamples.map {
        RawProcessSample(process: $0.process, cpuPercent: $0.cpuPercent)
    }

    let store = RuntimeStore(
        preferencesStore: InMemoryConsolePrefsStore(),
        portProbe: probe,
        processLogService: ProcessLogService(portProbe: probe),
        currentUIDProvider: { 501 }
    )
    _ = store.createSavedProject(
        name: "My SaaS",
        processes: [SavedProjectProcess(name: "api", command: "npm start", workingDirectory: "/Users/dev/api", port: 4000)]
    )
    store.setConsoleWindowOpen(true)

    let ollamaService = ComposeServiceInstance(
        containerID: "ai-ollama-1",
        serviceName: "llm",
        imageName: "ollama/ollama:latest",
        state: "running",
        publishedPorts: [11434]
    )
    let exitedAIService = ComposeServiceInstance(
        containerID: "ai-vllm-exited",
        serviceName: "vllm",
        imageName: "vllm/vllm-openai:latest",
        state: "exited",
        publishedPorts: []
    )
    let nginxService = ComposeServiceInstance(
        containerID: "web-nginx-1",
        serviceName: "nginx",
        imageName: "nginx:alpine",
        state: "running",
        publishedPorts: [8080]
    )
    let aiStack = ComposeStack(
        projectName: "ai-stack",
        workingDirectory: "/Users/dev/ai-stack",
        status: .partial,
        services: [ollamaService, exitedAIService, nginxService]
    )
    let qdrantStandalone = ConsoleSidebarContainerItem(
        containerID: "db-qdrant-1",
        projectName: "Standalone",
        serviceName: "qdrant",
        imageName: "qdrant/qdrant:latest",
        state: "running",
        publishedPorts: [6333],
        workingDirectory: ""
    )

    await store.applyComposeSnapshot(
        stacks: [aiStack],
        ports: [
            ListeningPort(
                id: "compose:11434:ai-ollama-1",
                port: 11434,
                pid: 0,
                processName: "llm (compose)",
                tier: .unattachedDev,
                source: .composeService,
                composeProjectName: "ai-stack",
                composeServiceName: "llm",
                containerImageName: "ollama/ollama:latest"
            )
        ],
        standaloneContainers: [qdrantStandalone],
        daemonOnline: true
    )

    // 1. AI tab omits Saved Projects, lists host AI agents + running Docker AI containers, excludes Dev/DB/Docker/Other and exited AI containers
    store.consoleTab = .aiAgents
    #expect(store.consoleSavedProjects.isEmpty)
    #expect(Set(store.filteredConsoleProcesses.map(\.pid)) == [6101, 6102])
    #expect(store.filteredConsoleContainers.map(\.containerID) == ["ai-ollama-1"])

    store.consoleSearchQuery = "ollama"
    #expect(store.filteredConsoleProcesses.isEmpty)
    #expect(store.filteredConsoleContainers.map(\.containerID) == ["ai-ollama-1"])
    store.consoleSearchQuery = ""

    // 2. Docker tab excludes AI containers (running and stopped), keeping nginx only
    store.consoleTab = .docker
    #expect(store.filteredConsoleContainers.map(\.containerID) == ["web-nginx-1"])

    // 3. DB tab keeps qdrant
    store.consoleTab = .databases
    #expect(store.filteredConsoleContainers.map(\.containerID) == ["db-qdrant-1"])

    // 4. Dev tab keeps node in claude-clone dir and Saved Projects
    store.consoleTab = .dev
    #expect(store.consoleSavedProjects.count == 1)
    #expect(store.filteredConsoleProcesses.map(\.pid) == [6103])

    // 5. Deep-link navigation aligns Console tab to .aiAgents for host AI ports, Docker AI containers, and stopped AI history rows
    let claudePort = ListeningPort(
        port: 62680,
        pid: 6102,
        processName: "disclaimer",
        executablePath: "/Applications/Claude.app/Contents/Helpers/disclaimer",
        workingDirectory: "/Users/dev/web",
        rootCommand: claudeHelperProc.commandLine,
        tier: .workspaceOwned
    )
    store.openConsole(for: claudePort)
    #expect(store.consoleTab == .aiAgents)
    #expect(store.selectedConsoleTarget == .hostProcess(pid: 6102))

    store.consoleTab = .dev
    store.openConsole(for: aiStack, service: ollamaService)
    #expect(store.consoleTab == .aiAgents)
    #expect(store.selectedConsoleTarget == .container(containerID: "ai-ollama-1", projectName: "ai-stack", serviceName: "llm"))

    let stoppedHostAIRow = HistoryRowProjection(
        id: "stopped-host-ai",
        port: 4310,
        processName: "codex",
        command: "codex --port 4310",
        workingDirectory: "/Users/dev/web",
        isDocker: false,
        isRunning: false,
        lastSeenAt: Date(),
        livePort: nil,
        supervisedProcess: nil,
        historyItem: nil
    )
    store.consoleTab = .dev
    store.openConsole(forHistoryRow: stoppedHostAIRow)
    #expect(store.consoleTab == .aiAgents)

    let stoppedDockerAIRow = HistoryRowProjection(
        id: "stopped-docker-ai",
        port: 3005,
        processName: "open-webui (compose)",
        command: nil,
        workingDirectory: "/Users/dev/ai-stack",
        isDocker: true,
        isRunning: false,
        lastSeenAt: Date(),
        livePort: nil,
        supervisedProcess: nil,
        historyItem: nil
    )
    store.consoleTab = .docker
    store.openConsole(forHistoryRow: stoppedDockerAIRow)
    #expect(store.consoleTab == .aiAgents)
}
