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
    let liveHostRedisProc = RawProcessInfo(
        pid: 105,
        ppid: 1,
        pgid: 105,
        uid: 501,
        name: "redis-server",
        executablePath: "/opt/homebrew/bin/redis-server",
        workingDirectory: "/opt/homebrew/var",
        commandLine: "redis-server *:6379"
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
        RawPortSample(port: 6379, process: liveHostRedisProc, cpuPercent: 0.8),
        RawPortSample(port: 54320, process: dockerBackendProxyProc, cpuPercent: 0.5),
        RawPortSample(port: 44950, process: figmaProc, cpuPercent: 0.3)
    ])

    let clockNow = Date(timeIntervalSince1970: 1_700_000_200)
    let store = RuntimeStore(
        preferencesStore: prefsStore,
        portProbe: probe,
        dateProvider: { clockNow }
    )

    let composeDBPort = ListeningPort(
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
        containerImageName: "postgres:16-alpine",
        isRestartable: false
    )
    let composeWebPort = ListeningPort(
        id: "compose:8080:c2:nginx",
        port: 8080,
        pid: 0,
        processName: "nginx (compose)",
        workingDirectory: otherDir.path,
        rootWorkingDirectory: otherDir.path,
        tier: .unattachedDev,
        source: .composeService,
        composeProjectName: "infra",
        composeServiceName: "nginx",
        containerImageName: "nginx:alpine",
        isRestartable: false
    )
    let composeStack = ComposeStack(
        projectName: "infra",
        workingDirectory: otherDir.path,
        status: .running,
        services: [
            ComposeServiceInstance(containerID: "c1", serviceName: "db", imageName: "postgres:16-alpine", state: "running", publishedPorts: [5432]),
            ComposeServiceInstance(containerID: "c2", serviceName: "nginx", imageName: "nginx:alpine", state: "running", publishedPorts: [8080])
        ]
    )

    await store.applyComposeSnapshot(stacks: [composeStack], ports: [composeDBPort, composeWebPort], daemonOnline: true)

    // 1. Default tab is .dev, history is enabled by default, and menubar only shows active items
    #expect(store.selectedPopoverTab == .dev)
    #expect(store.featureFlags.isProcessHistoryEnabled == true)

    let devProj = store.popoverProjection
    #expect(devProj.savedProjects.count == 1)
    #expect(devProj.savedProjects.first?.project.id == savedProject.id)
    #expect(devProj.savedProjects.first?.runningCount == 1)
    // Only live unowned Dev port (:3001); omits :5173 (saved), :4000 (stopped history), DB, Docker, and Other
    #expect(devProj.historyItems.map(\.port) == [3001])
    #expect(devProj.historyItems.allSatisfy { $0.isRunning })
    #expect(devProj.composeStacks.isEmpty)

    // Search in Dev tab does not leak DB, Docker, or Other items
    store.searchQuery = "5432"
    #expect(store.popoverProjection.historyItems.isEmpty)
    #expect(store.popoverProjection.composeStacks.isEmpty)
    store.searchQuery = "Figma"
    #expect(store.popoverProjection.historyItems.isEmpty)
    store.searchQuery = ""

    // 2. Switch to DB tab -> hides Saved Projects and Compose stacks, shows host DB (:6379) + Docker DB (:5432)
    store.selectedPopoverTab = .databases
    let dbProj = store.popoverProjection
    #expect(dbProj.savedProjects.isEmpty)
    #expect(dbProj.composeStacks.isEmpty)
    #expect(Set(dbProj.historyItems.map(\.port)) == [5432, 6379])
    #expect(dbProj.historyItems.allSatisfy { $0.isRunning })

    // 3. Switch to Docker tab -> hides Saved Projects, shows Compose stacks + non-DB Docker ports (nginx + proxy)
    store.selectedPopoverTab = .docker
    let dockerProj = store.popoverProjection
    #expect(dockerProj.savedProjects.isEmpty)
    #expect(dockerProj.composeStacks.map(\.projectName) == ["infra"])
    #expect(Set(dockerProj.historyItems.map(\.port)) == [8080, 54320])
    #expect(dockerProj.historyItems.allSatisfy { $0.isDocker && $0.isRunning })

    store.searchQuery = "54320"
    #expect(store.popoverProjection.historyItems.map(\.port) == [54320])
    store.searchQuery = ""

    // 4. Switch to Other tab -> hides Saved Projects and Compose stacks, shows non-Docker system/app ports (:44950 Figma)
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
    let stoppedDockerDBHistory = PortHistoryItem(
        port: 6379,
        processName: "redis (compose)",
        command: nil,
        workingDirectory: otherDir.path,
        isDocker: true,
        firstSeenAt: Date(timeIntervalSince1970: 1_700_000_020),
        lastSeenAt: Date(timeIntervalSince1970: 1_700_000_090)
    )
    let stoppedHostDBHistory = PortHistoryItem(
        port: 5432,
        processName: "postgres",
        command: "/opt/homebrew/bin/postgres -D /tmp/pg",
        workingDirectory: otherDir.path,
        isDocker: false,
        firstSeenAt: Date(timeIntervalSince1970: 1_700_000_025),
        lastSeenAt: Date(timeIntervalSince1970: 1_700_000_085)
    )
    let stoppedDockerWebHistory = PortHistoryItem(
        port: 8080,
        processName: "nginx (compose)",
        command: nil,
        workingDirectory: otherDir.path,
        isDocker: true,
        firstSeenAt: Date(timeIntervalSince1970: 1_700_000_030),
        lastSeenAt: Date(timeIntervalSince1970: 1_700_000_095)
    )
    try prefsStore.save(
        AppPreferences(
            savedProjects: [savedProject],
            portHistory: [stoppedHostHistory, stoppedDockerDBHistory, stoppedHostDBHistory, stoppedDockerWebHistory]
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

    // Menubar popover only displays active ports, never stopped history
    #expect(store.popoverProjection.historyItems.map(\.port) == [3001])
    #expect(store.popoverProjection.historyItems.map(\.isRunning) == [true])

    store.selectedPopoverTab = .databases
    #expect(store.popoverProjection.historyItems.isEmpty)

    store.selectedPopoverTab = .docker
    #expect(store.popoverProjection.historyItems.isEmpty)

    // Console app displays stopped history per tab, collapsed by default
    #expect(store.isConsoleHistoryExpanded(for: .dev, queryActive: false, hasMatches: true) == false)
    #expect(store.isConsoleHistoryExpanded(for: .dev, queryActive: true, hasMatches: true) == true)
    store.toggleConsoleHistoryExpanded(for: .dev)
    #expect(store.isConsoleHistoryExpanded(for: .dev, queryActive: false, hasMatches: true) == true)

    store.consoleTab = .dev
    #expect(store.consoleHistoryItems.map(\.port) == [4000])
    #expect(store.consoleHistoryItems.allSatisfy { !$0.isRunning })

    store.consoleTab = .databases
    #expect(store.consoleHistoryItems.map(\.port) == [6379, 5432])
    #expect(store.consoleHistoryItems.allSatisfy { !$0.isRunning })

    store.consoleTab = .docker
    #expect(store.consoleHistoryItems.map(\.port) == [8080])
    #expect(store.consoleHistoryItems.allSatisfy { !$0.isRunning })

    // Console search filters stopped history
    store.consoleTab = .databases
    store.consoleSearchQuery = "redis"
    #expect(store.consoleHistoryItems.map(\.port) == [6379])
    store.consoleSearchQuery = ""
}

@MainActor
@Test func runtimeStoreConsoleHistoryGroupsMultiPortProcessesAfterSearch() throws {
    let tempBase = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempBase, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }
    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let history = [
        PortHistoryItem(port: 9001, processName: "minio", command: "minio server", workingDirectory: "/tmp/a", lastSeenAt: now),
        PortHistoryItem(port: 9000, processName: "minio", command: "minio  server", workingDirectory: "/tmp/a", lastSeenAt: now),
        PortHistoryItem(port: 9002, processName: "minio", command: "minio server", workingDirectory: "/tmp/b", lastSeenAt: now),
        PortHistoryItem(port: 3000, processName: "node", command: "node app.js", lastSeenAt: now.addingTimeInterval(-1)),
        PortHistoryItem(port: 3001, processName: "node", command: "node app.js", lastSeenAt: now),
        PortHistoryItem(port: 11434, processName: "ollama", command: "ollama serve", lastSeenAt: now),
        PortHistoryItem(port: 11435, processName: "ollama", command: "ollama serve", lastSeenAt: now),
        PortHistoryItem(port: 8080, processName: "nginx", command: "nginx", isDocker: true, lastSeenAt: now),
        PortHistoryItem(port: 8081, processName: "nginx", command: "nginx", isDocker: true, lastSeenAt: now)
    ]
    try prefsStore.save(AppPreferences(portHistory: history))
    let store = RuntimeStore(
        featureFlags: DevBarFeatureFlags(isProcessHistoryEnabled: true),
        preferencesStore: prefsStore,
        portProbe: StubFilterPortProbe()
    )

    store.consoleTab = .dev
    #expect(store.consoleHistoryItems.map(\.port) == [3001])
    store.consoleTab = .aiAgents
    #expect(store.consoleHistoryItems.map(\.port) == [11434])
    store.consoleTab = .docker
    #expect(store.consoleHistoryItems.map(\.port) == [8080])
    store.consoleTab = .databases
    #expect(store.consoleHistoryItems.map(\.port) == [9000, 9002])
    store.consoleSearchQuery = "9001"
    #expect(store.consoleHistoryItems.map(\.port) == [9001])
    #expect(store.preferences.portHistory == history)
}

@MainActor
@Test func runtimeStoreKeepsOfflineDockerStacksInConsoleOnlyAndActiveOnlyInPopover() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-offline-docker-\(UUID().uuidString)", isDirectory: true)
    let repoDir = tempBase.appendingPathComponent("infra-repo", isDirectory: true)
    try FileManager.default.createDirectory(at: repoDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let gitInit = Process()
    gitInit.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    gitInit.currentDirectoryURL = repoDir
    gitInit.arguments = ["init", "-b", "main"]
    gitInit.standardOutput = Pipe()
    gitInit.standardError = Pipe()
    try gitInit.run()
    gitInit.waitUntilExit()
    #expect(gitInit.terminationStatus == 0)

    let manifestPath = repoDir.appendingPathComponent("docker-compose.yml").path
    try "services:\n  web:\n    image: nginx\n".write(toFile: manifestPath, atomically: true, encoding: .utf8)

    let repoIndex = WorkspaceRepoIndex()
    await repoIndex.configureWatchedRoots([tempBase.path])

    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let store = RuntimeStore(
        preferencesStore: prefsStore,
        repoIndex: repoIndex,
        portProbe: StubFilterPortProbe(listenerSamples: [])
    )
    await store.refreshNow()

    // 1. When Docker daemon is offline, menubar hides offline stacks while console shows them in Offline (collapsed by default)
    await store.applyComposeSnapshot(stacks: [], ports: [], daemonOnline: false)

    store.selectedPopoverTab = .docker
    #expect(store.popoverProjection.composeStacks.isEmpty)
    #expect(store.popoverProjection.isEmpty)

    store.consoleTab = .docker
    #expect(store.consoleOfflineComposeStacks.map(\.projectName) == ["infra-repo"])
    #expect(store.consoleOfflineComposeStacks.first?.status == .daemonOffline)
    #expect(store.isConsoleHistoryExpanded(for: .docker, queryActive: false, hasMatches: true) == false)

    // Non-Docker console tabs do not show offline compose stacks
    store.consoleTab = .dev
    #expect(store.consoleOfflineComposeStacks.isEmpty)

    // 2. When Docker daemon is online and stack is stopped, still hidden from menubar and shown in console Offline
    await store.applyComposeSnapshot(stacks: [], ports: [], daemonOnline: true)
    store.selectedPopoverTab = .docker
    #expect(store.popoverProjection.composeStacks.isEmpty)
    store.consoleTab = .docker
    #expect(store.consoleOfflineComposeStacks.map(\.projectName) == ["infra-repo"])
    #expect(store.consoleOfflineComposeStacks.first?.status == .stopped)

    // Search filters offline compose stacks in console
    store.consoleSearchQuery = "infra"
    #expect(store.consoleOfflineComposeStacks.map(\.projectName) == ["infra-repo"])
    store.consoleSearchQuery = "nonexistent"
    #expect(store.consoleOfflineComposeStacks.isEmpty)
    store.consoleSearchQuery = ""

    // 3. When stack is running, menubar shows it and console Offline no longer lists it
    let runningStack = ComposeStack(
        projectName: "infra-repo",
        workingDirectory: repoDir.path,
        manifestPath: manifestPath,
        status: .running,
        services: [
            ComposeServiceInstance(containerID: "c-1", serviceName: "web", state: "running", publishedPorts: [8080])
        ]
    )
    await store.applyComposeSnapshot(stacks: [runningStack], ports: [], daemonOnline: true)
    store.selectedPopoverTab = .docker
    #expect(store.popoverProjection.composeStacks.map(\.projectName) == ["infra-repo"])
    store.consoleTab = .docker
    #expect(store.consoleOfflineComposeStacks.isEmpty)
}

@MainActor
@Test func runtimeStorePopoverAIAgentsTabProjectionSearchScopingAndStoppedHistory() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-filter-ai-\(UUID().uuidString)", isDirectory: true)
    let webDir = tempBase.appendingPathComponent("web", isDirectory: true)
    let claudeCloneDir = tempBase.appendingPathComponent("claude-clone", isDirectory: true)
    let otherDir = tempBase.appendingPathComponent("other", isDirectory: true)
    try FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: claudeCloneDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: otherDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let savedWeb = SavedProjectProcess(name: "web", command: "pnpm dev", workingDirectory: webDir.path, port: 5173)
    let savedProject = SavedProject(name: "My SaaS", processes: [savedWeb])

    let stoppedHostAIHistory = PortHistoryItem(
        port: 4310,
        processName: "codex",
        command: "codex --port 4310",
        workingDirectory: webDir.path,
        isDocker: false,
        firstSeenAt: Date(timeIntervalSince1970: 1_700_000_010),
        lastSeenAt: Date(timeIntervalSince1970: 1_700_000_060)
    )
    let stoppedDockerAIHistory = PortHistoryItem(
        port: 3009,
        processName: "open-webui (compose)",
        command: nil,
        workingDirectory: otherDir.path,
        isDocker: true,
        firstSeenAt: Date(timeIntervalSince1970: 1_700_000_020),
        lastSeenAt: Date(timeIntervalSince1970: 1_700_000_070)
    )
    try prefsStore.save(
        AppPreferences(
            savedProjects: [savedProject],
            portHistory: [stoppedHostAIHistory, stoppedDockerAIHistory]
        )
    )

    let claudeHelperProc = RawProcessInfo(
        pid: 201,
        ppid: 1,
        pgid: 201,
        uid: 501,
        name: "disclaimer",
        executablePath: "/Applications/Claude.app/Contents/Helpers/disclaimer",
        workingDirectory: webDir.path,
        commandLine: "/Applications/Claude.app/Contents/Helpers/disclaimer --pgroup -- \"/Users/dev/Library/Application Support/Claude/claude-code/2.1.0/claude\""
    )
    let ollamaHostProc = RawProcessInfo(
        pid: 202,
        ppid: 1,
        pgid: 202,
        uid: 501,
        name: "ollama",
        executablePath: "/usr/local/bin/ollama",
        workingDirectory: "/",
        commandLine: "ollama serve"
    )
    let workspaceDevProc = RawProcessInfo(
        pid: 203,
        ppid: 1,
        pgid: 203,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: webDir.path,
        commandLine: "npm run dev"
    )
    let claudeCloneDevProc = RawProcessInfo(
        pid: 204,
        ppid: 1,
        pgid: 204,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: claudeCloneDir.path,
        commandLine: "node \(claudeCloneDir.path)/server.js"
    )

    let probe = StubFilterPortProbe(listenerSamples: [
        RawPortSample(port: 62680, process: claudeHelperProc, cpuPercent: 1.5),
        RawPortSample(port: 11434, process: ollamaHostProc, cpuPercent: 4.0),
        RawPortSample(port: 3000, process: workspaceDevProc, cpuPercent: 2.0),
        RawPortSample(port: 3002, process: claudeCloneDevProc, cpuPercent: 1.0)
    ])

    let store = RuntimeStore(
        featureFlags: DevBarFeatureFlags(isProcessHistoryEnabled: true),
        preferencesStore: prefsStore,
        portProbe: probe,
        dateProvider: { Date(timeIntervalSince1970: 1_700_000_200) }
    )

    let composeAIDockerPort = ListeningPort(
        id: "compose:3005:c-ai:open-webui",
        port: 3005,
        pid: 0,
        processName: "open-webui (compose)",
        workingDirectory: otherDir.path,
        rootWorkingDirectory: otherDir.path,
        tier: .unattachedDev,
        source: .composeService,
        composeProjectName: "ai-stack",
        composeServiceName: "open-webui",
        containerImageName: "ghcr.io/open-webui/open-webui:main",
        isRestartable: false
    )
    let composeDBPort = ListeningPort(
        id: "compose:5432:c-db:postgres",
        port: 5432,
        pid: 0,
        processName: "postgres (compose)",
        workingDirectory: otherDir.path,
        rootWorkingDirectory: otherDir.path,
        tier: .unattachedDev,
        source: .composeService,
        composeProjectName: "ai-stack",
        composeServiceName: "postgres",
        containerImageName: "postgres:16-alpine",
        isRestartable: false
    )
    let composeStack = ComposeStack(
        projectName: "ai-stack",
        workingDirectory: otherDir.path,
        status: .running,
        services: [
            ComposeServiceInstance(containerID: "c-ai", serviceName: "open-webui", imageName: "ghcr.io/open-webui/open-webui:main", state: "running", publishedPorts: [3005]),
            ComposeServiceInstance(containerID: "c-db", serviceName: "postgres", imageName: "postgres:16-alpine", state: "running", publishedPorts: [5432])
        ]
    )
    await store.applyComposeSnapshot(stacks: [composeStack], ports: [composeAIDockerPort, composeDBPort], daemonOnline: true)

    // Dev tab keeps Saved Projects and non-AI dev ports (:3000, :3002), excluding AI ports
    #expect(store.selectedPopoverTab == .dev)
    #expect(store.popoverProjection.savedProjects.count == 1)
    #expect(Set(store.popoverProjection.historyItems.map(\.port)) == [3000, 3002])

    // AI tab omits Saved Projects and Compose stacks, shows active host AI (:62680, :11434) and Docker AI (:3005) in menubar
    store.selectedPopoverTab = .aiAgents
    let aiProj = store.popoverProjection
    #expect(aiProj.savedProjects.isEmpty)
    #expect(aiProj.composeStacks.isEmpty)
    #expect(Set(aiProj.historyItems.map(\.port)) == [3005, 11434, 62680])
    #expect(aiProj.historyItems.allSatisfy { $0.isRunning })

    // Stopped AI history (:4310, :3009) appears in the Console app AI tab
    store.consoleTab = .aiAgents
    #expect(Set(store.consoleHistoryItems.map(\.port)) == [3009, 4310])
    #expect(store.consoleHistoryItems.allSatisfy { !$0.isRunning })

    // Search scoping inside AI tab does not leak Dev or DB items
    store.searchQuery = "ollama"
    #expect(store.popoverProjection.historyItems.map(\.port) == [11434])
    store.searchQuery = "3000"
    #expect(store.popoverProjection.historyItems.isEmpty)
    store.searchQuery = "5432"
    #expect(store.popoverProjection.historyItems.isEmpty)
    store.searchQuery = ""
}
