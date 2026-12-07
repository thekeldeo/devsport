import Foundation
import Testing
@testable import DevBarCore

private final class StubFilterPortProbe: PortProbing, @unchecked Sendable {
    var listenerSamples: [RawPortSample]

    init(listenerSamples: [RawPortSample] = []) {
        self.listenerSamples = listenerSamples
    }

    func scanListeners() -> [RawPortSample] {
        listenerSamples
    }

    func inspectProcess(pid: Int32) -> RawProcessInfo? {
        listenerSamples.first { $0.process.pid == pid }?.process
    }
}

@MainActor
@Test func runtimeStoreFilterProjectionsHideDockerByDefaultAndCombineFilters() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-filter-proj-\(UUID().uuidString)", isDirectory: true)
    let webDir = tempBase.appendingPathComponent("web", isDirectory: true)
    let apiDir = tempBase.appendingPathComponent("api", isDirectory: true)
    let otherDir = tempBase.appendingPathComponent("other", isDirectory: true)
    try FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: apiDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: otherDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let prefsURL = tempBase.appendingPathComponent("prefs.json")
    let prefsStore = PreferencesStore(jsonFileURL: prefsURL)

    let savedWeb = SavedProjectProcess(name: "web", command: "pnpm dev", workingDirectory: webDir.path, port: 5173)
    let savedStopped = SavedProjectProcess(name: "worker", command: "python3 worker.py", workingDirectory: apiDir.path, port: 9100)
    let savedProject = SavedProject(name: "My SaaS", processes: [savedWeb, savedStopped])

    let stoppedHostHistory = PortHistoryItem(
        port: 4000,
        processName: "go",
        command: "go run ./cmd/server",
        workingDirectory: otherDir.path,
        isDocker: false,
        firstSeenAt: Date(timeIntervalSince1970: 1_700_000_010),
        lastSeenAt: Date(timeIntervalSince1970: 1_700_000_050)
    )
    let stoppedDockerHistory = PortHistoryItem(
        port: 6379,
        processName: "redis (compose)",
        command: nil,
        workingDirectory: otherDir.path,
        isDocker: true,
        firstSeenAt: Date(timeIntervalSince1970: 1_700_000_020),
        lastSeenAt: Date(timeIntervalSince1970: 1_700_000_090)
    )
    // Duplicate of savedStopped in history: must be omitted from History
    let ownedStoppedHistory = PortHistoryItem(
        port: 9100,
        processName: "python3",
        command: "python3 worker.py",
        workingDirectory: apiDir.path,
        isDocker: false,
        firstSeenAt: Date(timeIntervalSince1970: 1_700_000_030),
        lastSeenAt: Date(timeIntervalSince1970: 1_700_000_080)
    )

    try prefsStore.save(
        AppPreferences(
            savedProjects: [savedProject],
            portHistory: [stoppedHostHistory, stoppedDockerHistory, ownedStoppedHistory]
        )
    )

    let liveOwnedPortProc = RawProcessInfo(
        pid: 101,
        ppid: 1,
        pgid: 101,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: webDir.path,
        commandLine: "pnpm dev"
    )
    let liveUnownedDevProc = RawProcessInfo(
        pid: 102,
        ppid: 1,
        pgid: 102,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: otherDir.path,
        commandLine: "node live-api.js"
    )
    let dockerBackendProxyProc = RawProcessInfo(
        pid: 103,
        ppid: 1,
        pgid: 103,
        uid: 501,
        name: "com.docker.backend",
        executablePath: "/Applications/Docker.app/Contents/MacOS/com.docker.backend",
        workingDirectory: "/"
    )

    let probe = StubFilterPortProbe(listenerSamples: [
        RawPortSample(port: 5173, process: liveOwnedPortProc, cpuPercent: 1.0),
        RawPortSample(port: 3001, process: liveUnownedDevProc, cpuPercent: 2.0),
        RawPortSample(port: 54320, process: dockerBackendProxyProc, cpuPercent: 0.5)
    ])

    let clockNow = Date(timeIntervalSince1970: 1_700_000_200)
    let store = RuntimeStore(
        preferencesStore: prefsStore,
        portProbe: probe,
        dateProvider: { clockNow }
    )

    let composePort = ListeningPort(
        id: "compose:5432:c1:db",
        port: 5432,
        pid: 0,
        processName: "db (compose)",
        workingDirectory: otherDir.path,
        rootWorkingDirectory: otherDir.path,
        tier: .unattachedDev,
        source: .composeService,
        composeProjectName: "infra",
        composeServiceName: "db",
        isRestartable: false
    )
    let composeStack = ComposeStack(
        projectName: "infra",
        workingDirectory: otherDir.path,
        status: .running,
        services: [ComposeServiceInstance(containerID: "c1", serviceName: "db", state: "running", publishedPorts: [5432])]
    )

    await store.applyComposeSnapshot(stacks: [composeStack], ports: [composePort], daemonOnline: true)

    // 1. Default preferences: Docker OFF, Running only OFF
    #expect(store.showDockerItems == false)
    #expect(store.showRunningOnly == false)

    let defaultProj = store.popoverProjection
    // Saved projects come first and match :5173 live, :9100 stopped
    #expect(defaultProj.savedProjects.count == 1)
    #expect(defaultProj.savedProjects.first?.project.id == savedProject.id)
    #expect(defaultProj.savedProjects.first?.runningCount == 1)

    // History omits :5173 (live saved), :9100 (stopped saved), :5432 (docker compose), :6379 (docker history), :54320 (docker proxy)
    // Remaining history: :3001 (live) first, then :4000 (stopped)
    #expect(defaultProj.historyItems.map(\.port) == [3001, 4000])
    #expect(defaultProj.historyItems.map(\.isRunning) == [true, false])
    #expect(defaultProj.composeStacks.isEmpty)

    // Search for hidden Docker item while Docker filter is OFF -> must stay hidden
    store.searchQuery = "5432"
    #expect(store.popoverProjection.historyItems.isEmpty)
    #expect(store.popoverProjection.composeStacks.isEmpty)
    store.searchQuery = ""

    // 2. Toggle Show Docker ON -> persists and reveals Docker items + Compose stack
    store.showDockerItems = true
    #expect(prefsStore.load().showDockerItems == true)

    let withDocker = store.popoverProjection
    #expect(withDocker.composeStacks.map(\.projectName) == ["infra"])
    // Live items (:3001, :5432) sorted before stopped items (:6379, :4000), each by lastSeenAt desc
    #expect(withDocker.historyItems.map(\.port) == [3001, 5432, 6379, 4000])
    #expect(withDocker.historyItems.contains { $0.port == 5432 && $0.isDocker && $0.isRunning })
    #expect(withDocker.historyItems.contains { $0.port == 6379 && $0.isDocker && !$0.isRunning })

    // Search for "5432" now reveals Docker item
    store.searchQuery = "5432"
    #expect(store.popoverProjection.historyItems.map(\.port) == [5432])
    #expect(store.popoverProjection.composeStacks.map(\.projectName) == ["infra"])
    store.searchQuery = ""

    // 3. Toggle Running only ON -> hides stopped History items while keeping Saved Projects
    store.showRunningOnly = true
    #expect(prefsStore.load().showRunningOnly == true)

    let runningOnlyProj = store.popoverProjection
    #expect(runningOnlyProj.savedProjects.count == 1)
    #expect(runningOnlyProj.savedProjects.first?.processes.count == 2)
    #expect(runningOnlyProj.historyItems.allSatisfy { $0.isRunning })
    #expect(!runningOnlyProj.historyItems.contains { $0.port == 4000 || $0.port == 6379 })

    // 4. Reloading store restores persisted filter toggles
    let reloaded = RuntimeStore(preferencesStore: prefsStore, portProbe: probe)
    #expect(reloaded.showDockerItems == true)
    #expect(reloaded.showRunningOnly == true)
}
