import Foundation
import Testing
@testable import DevBarCore

@Test func portTierOrderingPrioritizesWorkspaceThenUnattachedThenNoise() {
    let shuffled: [PortTier] = [.systemNoise, .workspaceOwned, .unattachedDev]
    #expect(shuffled.sorted() == [.workspaceOwned, .unattachedDev, .systemNoise])
    #expect(PortTier.workspaceOwned < PortTier.unattachedDev)
    #expect(PortTier.unattachedDev < PortTier.systemNoise)
}

@Test func domainModelsRoundTripThroughJSON() throws {
    let worktree = WorktreeEntry(
        path: "/tmp/projects/my-saas/",
        branch: "feat/billing",
        isDetachedHead: false,
        isMainWorktree: true,
        composeManifestPaths: ["/tmp/projects/my-saas/compose.yaml"]
    )
    let repo = WorkspaceRepo(
        rootPath: "/tmp/projects/my-saas",
        worktrees: [worktree]
    )
    let port = ListeningPort(
        port: 3000,
        pid: 4129,
        ppid: 4112,
        pgid: 4100,
        uid: 501,
        processName: "node",
        workingDirectory: "/tmp/projects/my-saas",
        rootCommand: "pnpm run dev",
        rootWorkingDirectory: "/tmp/projects/my-saas",
        rootPID: 4100,
        cpuPercent: 3.4,
        memoryBytes: 148_897_792,
        tier: .workspaceOwned,
        workspaceID: worktree.id,
        repoID: repo.id
    )
    let stack = ComposeStack(
        projectName: "my-saas",
        workingDirectory: "/tmp/projects/my-saas",
        manifestPath: "/tmp/projects/my-saas/compose.yaml",
        workspaceID: worktree.id,
        repoID: repo.id,
        status: .running,
        services: [
            ComposeServiceInstance(
                containerID: "abc123",
                serviceName: "postgres",
                imageName: "postgres:16-alpine",
                state: "running",
                publishedPorts: [5432]
            )
        ]
    )
    let dockerPort = ListeningPort(
        port: 5432,
        pid: 0,
        processName: "postgres",
        tier: .workspaceOwned,
        source: .composeService,
        composeProjectName: "my-saas",
        composeServiceName: "postgres",
        containerImageName: "postgres:16-alpine"
    )

    var ring = LogRingBuffer(capacity: 3)
    ring.appendContents(of: ["line-1", "line-2", "line-3", "line-4"])
    #expect(ring.lines == ["line-2", "line-3", "line-4"])

    let supervised = SupervisedProcess(
        port: 3000,
        workspacePath: "/tmp/projects/my-saas",
        command: "pnpm run dev",
        pid: 5500,
        pgid: 5500,
        state: .running,
        startedAt: Date(timeIntervalSince1970: 1_700_000_000),
        logBuffer: ring
    )

    let encoder = JSONEncoder()
    let decoder = JSONDecoder()

    #expect(try decoder.decode(WorkspaceRepo.self, from: encoder.encode(repo)) == repo)
    #expect(try decoder.decode(ListeningPort.self, from: encoder.encode(port)) == port)
    #expect(try decoder.decode(ListeningPort.self, from: encoder.encode(dockerPort)) == dockerPort)
    #expect(try decoder.decode(ComposeStack.self, from: encoder.encode(stack)) == stack)
    #expect(try decoder.decode(SupervisedProcess.self, from: encoder.encode(supervised)) == supervised)
    #expect(port.displayPort == ":3000")
    #expect(port.formattedMemory == "142 MB")
}

@Test func preferencesStorePersistsInBothJSONFileAndUserDefaults() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-prefs-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let jsonURL = tempDir.appendingPathComponent("prefs.json")
    let jsonStore = PreferencesStore(jsonFileURL: jsonURL)
    #expect(jsonStore.load() == AppPreferences())

    var prefs = AppPreferences(
        watchedWorkspaceRoots: ["/tmp/code/", "/tmp/code", "/tmp/work"],
        preferredIDEBundleID: "com.todesktop.230313mzl4w4u92",
        preferredTerminalBundleID: "com.mitchellh.ghostty",
        workspaceRestartCommands: ["/tmp/code/api/": "  pnpm dev  "],
        launchAtLogin: true,
        showSystemNoisePorts: false
    )
    prefs.addWorkspaceRoot("/tmp/extra")
    try jsonStore.save(prefs)

    let loadedJSON = jsonStore.load()
    #expect(loadedJSON == prefs)
    #expect(loadedJSON.watchedWorkspaceRoots == ["/tmp/code", "/tmp/work", "/tmp/extra"])
    #expect(loadedJSON.restartCommand(forWorkspace: "/tmp/code/api") == "pnpm dev")

    let suiteName = "com.thekeldeo.devbar.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let defaultsStore = PreferencesStore(userDefaults: defaults, key: "prefs")
    try defaultsStore.save(prefs)
    #expect(defaultsStore.load() == prefs)
}

@Test func appPreferencesDecodesLegacyJSONAndRoundTripsSavedProjectsAndHistory() throws {
    let legacyJSON = """
    {
      "watchedWorkspaceRoots": ["/tmp/code"],
      "launchAtLogin": true,
      "showSystemNoisePorts": false
    }
    """
    let legacyData = try #require(legacyJSON.data(using: .utf8))
    let decodedLegacy = try JSONDecoder().decode(AppPreferences.self, from: legacyData)

    #expect(decodedLegacy.savedProjects.isEmpty)
    #expect(decodedLegacy.portHistory.isEmpty)
    #expect(decodedLegacy.showDockerItems == false)
    #expect(decodedLegacy.showRunningOnly == false)
    #expect(decodedLegacy.ignoredProcessRules.isEmpty)
    #expect(decodedLegacy.savedProcessAttachmentHints.isEmpty)

    let procWeb = SavedProjectProcess(
        name: "web",
        command: "pnpm dev",
        workingDirectory: "/tmp/my-saas/web/",
        port: 5173
    )
    let procAPI = SavedProjectProcess(
        name: "api",
        command: "uvicorn main:app --reload",
        workingDirectory: "/tmp/my-saas/api",
        port: 8000
    )
    let project = SavedProject(
        name: "My SaaS",
        processes: [procWeb, procAPI],
        createdAt: Date(timeIntervalSince1970: 1_700_000_000),
        updatedAt: Date(timeIntervalSince1970: 1_700_000_100)
    )
    let historyItem = PortHistoryItem(
        port: 5173,
        processName: "vite",
        command: "  pnpm   dev ",
        workingDirectory: "/tmp/my-saas/web/",
        isDocker: false,
        firstSeenAt: Date(timeIntervalSince1970: 1_700_000_000),
        lastSeenAt: Date(timeIntervalSince1970: 1_700_000_200)
    )
    #expect(historyItem.command == "pnpm dev")
    #expect(historyItem.id == PortHistoryItem.deduplicationKey(
        workingDirectory: "/tmp/my-saas/web",
        command: "pnpm dev",
        port: 5173
    ))

    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-prefs-saved-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let store = PreferencesStore(jsonFileURL: tempDir.appendingPathComponent("prefs.json"))
    let ignoreRules: [IgnoredProcessRule] = [
        .hostProcess(processName: "node", commandLine: "pnpm dev", workingDirectory: "/tmp/my-saas/web"),
        .container(projectName: "my-saas", serviceName: "redis")
    ]
    let hint = SavedProcessAttachmentHint(
        pid: 9100,
        rootPID: 9090,
        pgid: 9090,
        processStartTimeMicros: 1_700_000_000_123_456,
        workingDirectory: "/tmp/my-saas/api/",
        command: "  ./run-local.sh   rest-api ",
        updatedAt: Date(timeIntervalSince1970: 1_700_000_300)
    )
    #expect(hint.command == "./run-local.sh rest-api")

    let prefs = AppPreferences(
        watchedWorkspaceRoots: ["/tmp/code"],
        savedProjects: [project],
        portHistory: [historyItem],
        showDockerItems: true,
        showRunningOnly: true,
        ignoredProcessRules: ignoreRules,
        savedProcessAttachmentHints: [procAPI.id.uuidString: hint]
    )

    try store.save(prefs)
    let reloaded = store.load()
    #expect(reloaded == prefs)
    #expect(reloaded.savedProjects == [project])
    #expect(reloaded.portHistory == [historyItem])
    #expect(reloaded.showDockerItems == true)
    #expect(reloaded.showRunningOnly == true)
    #expect(reloaded.ignoredProcessRules == ignoreRules)
    #expect(reloaded.savedProcessAttachmentHints == [procAPI.id.uuidString: hint])
}

@Test func runtimeTabMetadataAndOrderingIncludeDatabasesAndAIAgents() {
    #expect(RuntimeTab.allCases == [.dev, .databases, .aiAgents, .docker, .other])
    #expect(RuntimeTab.databases.displayName == "DB")
    #expect(RuntimeTab.databases.systemImage == "cylinder.split.1x2")
    #expect(RuntimeTab.aiAgents.displayName == "AI")
    #expect(RuntimeTab.aiAgents.systemImage == "sparkles")
}

@Test func drawerLineIdentitySurvivesRollover() {
    var ring = LogRingBuffer(capacity: SupervisedProcess.defaultLogCapacity)
    for batch in 0..<13 {
        ring.appendContents(of: (batch*500..<(batch+1)*500).map(String.init))
        let ending = (batch+1)*500
        let expected = (max(0, ending-2000)..<ending).map(String.init)
        #expect(ring.retainedIDs.last == UInt64(ending-1))
        #expect(ring.retainedIDs.map { ring[lineID: $0] } == expected)
        #expect(ring.lines.joined(separator: "\n") == expected.joined(separator: "\n"))
    }
}
