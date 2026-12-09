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
@Test func runtimeStorePopoverProjectionTabsAndDisabledHistoryByDefault() async throws {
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
    let figmaProc = RawProcessInfo(
        pid: 104,
        ppid: 1,
        pgid: 104,
        uid: 501,
        name: "Figma",
        executablePath: "/Applications/Figma.app/Contents/MacOS/Figma",
        workingDirectory: "/"
    )

    let probe = StubFilterPortProbe(listenerSamples: [
        RawPortSample(port: 5173, process: liveOwnedPortProc, cpuPercent: 1.0),
        RawPortSample(port: 3001, process: liveUnownedDevProc, cpuPercent: 2.0),
        RawPortSample(port: 54320, process: dockerBackendProxyProc, cpuPercent: 0.5),
        RawPortSample(port: 44950, process: figmaProc, cpuPercent: 0.3)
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

    // 1. Default tab is .dev and history feature flag is disabled
    #expect(store.selectedPopoverTab == .dev)
    #expect(store.featureFlags.isProcessHistoryEnabled == false)

    let devProj = store.popoverProjection
    #expect(devProj.savedProjects.count == 1)
    #expect(devProj.savedProjects.first?.project.id == savedProject.id)
    #expect(devProj.savedProjects.first?.runningCount == 1)
    // Only live unowned Dev port (:3001); omits :5173 (saved), :4000 (stopped history), Docker, and Other
    #expect(devProj.historyItems.map(\.port) == [3001])
    #expect(devProj.historyItems.allSatisfy { $0.isRunning })
    #expect(devProj.composeStacks.isEmpty)

    // Search in Dev tab does not leak Docker or Other items
    store.searchQuery = "5432"
    #expect(store.popoverProjection.historyItems.isEmpty)
    #expect(store.popoverProjection.composeStacks.isEmpty)
    store.searchQuery = "Figma"
    #expect(store.popoverProjection.historyItems.isEmpty)
    store.searchQuery = ""

    // 2. Switch to Docker tab -> hides Saved Projects, shows Compose stacks + Docker ports (compose + proxy), omits stopped Docker history
    store.selectedPopoverTab = .docker
    let dockerProj = store.popoverProjection
    #expect(dockerProj.savedProjects.isEmpty)
    #expect(dockerProj.composeStacks.map(\.projectName) == ["infra"])
    #expect(Set(dockerProj.historyItems.map(\.port)) == [5432, 54320])
    #expect(dockerProj.historyItems.allSatisfy { $0.isDocker && $0.isRunning })

    store.searchQuery = "54320"
    #expect(store.popoverProjection.historyItems.map(\.port) == [54320])
    store.searchQuery = ""

    // 3. Switch to Other tab -> hides Saved Projects and Compose stacks, shows non-Docker system/app ports (:44950 Figma)
    store.selectedPopoverTab = .other
    let otherProj = store.popoverProjection
    #expect(otherProj.savedProjects.isEmpty)
    #expect(otherProj.composeStacks.isEmpty)
    #expect(otherProj.historyItems.map(\.port) == [44950])
    #expect(otherProj.historyItems.first?.processName == "Figma")
}

@MainActor
@Test func runtimeStorePopoverProjectionIncludesStoppedHistoryWhenFeatureFlagEnabled() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-filter-history-on-\(UUID().uuidString)", isDirectory: true)
    let webDir = tempBase.appendingPathComponent("web", isDirectory: true)
    let otherDir = tempBase.appendingPathComponent("other", isDirectory: true)
    try FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: otherDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let savedWeb = SavedProjectProcess(name: "web", command: "pnpm dev", workingDirectory: webDir.path, port: 5173)
    let savedProject = SavedProject(name: "My SaaS", processes: [savedWeb])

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
    try prefsStore.save(
        AppPreferences(
            savedProjects: [savedProject],
            portHistory: [stoppedHostHistory, stoppedDockerHistory]
        )
    )

    let liveDevProc = RawProcessInfo(
        pid: 102,
        ppid: 1,
        pgid: 102,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: otherDir.path,
        commandLine: "node live-api.js"
    )
    let probe = StubFilterPortProbe(listenerSamples: [
        RawPortSample(port: 3001, process: liveDevProc, cpuPercent: 2.0)
    ])

    let store = RuntimeStore(
        featureFlags: DevBarFeatureFlags(isProcessHistoryEnabled: true),
        preferencesStore: prefsStore,
        portProbe: probe,
        dateProvider: { Date(timeIntervalSince1970: 1_700_000_200) }
    )
    await store.refreshNow()

    // Dev tab includes live :3001 and stopped :4000
    #expect(store.popoverProjection.historyItems.map(\.port) == [3001, 4000])
    #expect(store.popoverProjection.historyItems.map(\.isRunning) == [true, false])

    // Docker tab includes stopped Docker history :6379
    store.selectedPopoverTab = .docker
    #expect(store.popoverProjection.historyItems.map(\.port) == [6379])
    #expect(store.popoverProjection.historyItems.map(\.isRunning) == [false])

    // Running only hides stopped history rows in both tabs while keeping Saved Projects in Dev
    store.showRunningOnly = true
    #expect(store.popoverProjection.historyItems.isEmpty)

    store.selectedPopoverTab = .dev
    #expect(store.popoverProjection.savedProjects.count == 1)
    #expect(store.popoverProjection.historyItems.map(\.port) == [3001])
}
