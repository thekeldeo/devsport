import Foundation
import Testing
@testable import DevBarCore

@Test func appIdentityResolvesOutermostAppBundleAndFallsBackToProcessName() {
    let chromeMain = AppIdentity.resolve(
        executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        processName: "Google Chrome"
    )
    let chromeHelper = AppIdentity.resolve(
        executablePath: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/130.0/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper",
        processName: "Google Chrome Helper"
    )
    #expect(chromeMain.displayName == "Google Chrome")
    #expect(chromeHelper.displayName == "Google Chrome")
    #expect(chromeMain.groupID == RuntimeGroupID(rawValue: "app:/Applications/Google Chrome.app"))
    #expect(chromeHelper.groupID == chromeMain.groupID)
    #expect(chromeMain.bundlePath == "/Applications/Google Chrome.app")

    let redis = AppIdentity.resolve(
        executablePath: "/opt/homebrew/bin/redis-server",
        processName: "redis-server"
    )
    #expect(redis.displayName == "redis-server")
    #expect(redis.groupID == RuntimeGroupID(rawValue: "app:name:redis-server"))
    #expect(redis.bundlePath == nil)

    let nilPath = AppIdentity.resolve(
        executablePath: nil,
        processName: "worker-daemon"
    )
    #expect(nilPath.displayName == "worker-daemon")
    #expect(nilPath.groupID == RuntimeGroupID(rawValue: "app:name:worker-daemon"))
    #expect(nilPath.bundlePath == nil)
}

private struct StubLayoutPortProbe: PortProbing {
    let listenerSamples: [RawPortSample]
    let allProcessSamples: [RawProcessSample]

    func scanListeners() -> [RawPortSample] {
        listenerSamples
    }

    func inspectProcess(pid: Int32) -> RawProcessInfo? {
        allProcessSamples.first { $0.process.pid == pid }?.process
            ?? listenerSamples.first { $0.process.pid == pid }?.process
    }

    func scanAllProcesses() -> [RawProcessSample] {
        allProcessSamples
    }
}

private final class InMemoryLayoutPrefsStore: PreferencesPersisting, @unchecked Sendable {
    private let lock = NSLock()
    var stored: AppPreferences

    init(_ initial: AppPreferences = AppPreferences()) {
        self.stored = initial
    }

    func load() -> AppPreferences {
        lock.withLock { stored }
    }

    func save(_ preferences: AppPreferences) throws {
        lock.withLock { stored = preferences }
    }
}

@MainActor
@Test func runtimeLayoutAssignsProjectsPortlessProcessesChromeHelpersAndRedisUnderOther() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-layout-\(UUID().uuidString)", isDirectory: true)
    let codeRoot = tempBase.appendingPathComponent("code", isDirectory: true)
    let projectDir = codeRoot.appendingPathComponent("my-saas", isDirectory: true)
    let webSubdir = projectDir.appendingPathComponent("apps/web", isDirectory: true)
    try FileManager.default.createDirectory(at: webSubdir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    var env = ProcessInfo.processInfo.environment
    env["GIT_AUTHOR_NAME"] = "Dev"
    env["GIT_AUTHOR_EMAIL"] = "dev@example.com"
    env["GIT_COMMITTER_NAME"] = "Dev"
    env["GIT_COMMITTER_EMAIL"] = "dev@example.com"
    let gitInit = Process()
    gitInit.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    gitInit.arguments = ["init", "-b", "main"]
    gitInit.currentDirectoryURL = projectDir
    gitInit.environment = env
    gitInit.standardOutput = Pipe()
    gitInit.standardError = Pipe()
    try gitInit.run()
    gitInit.waitUntilExit()
    #expect(gitInit.terminationStatus == 0)

    let canonicalProject = CanonicalPath.resolve(projectDir.path)

    let nodeListener = RawProcessInfo(
        pid: 1001,
        ppid: 1,
        pgid: 1001,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: webSubdir.path,
        commandLine: "pnpm dev"
    )
    let vitestWorker = RawProcessInfo(
        pid: 1002,
        ppid: 1,
        pgid: 1002,
        uid: 501,
        name: "vitest",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: projectDir.path,
        commandLine: "vitest --watch"
    )
    let chromeMain = RawProcessInfo(
        pid: 2001,
        ppid: 1,
        pgid: 2001,
        uid: 501,
        name: "Google Chrome",
        executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        workingDirectory: "/"
    )
    let chromeHelper = RawProcessInfo(
        pid: 2002,
        ppid: 2001,
        pgid: 2001,
        uid: 501,
        name: "Google Chrome Helper",
        executablePath: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/130/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper",
        workingDirectory: "/"
    )
    let redisServer = RawProcessInfo(
        pid: 3001,
        ppid: 1,
        pgid: 3001,
        uid: 501,
        name: "redis-server",
        executablePath: "/opt/homebrew/bin/redis-server",
        workingDirectory: "/"
    )

    let probe = StubLayoutPortProbe(
        listenerSamples: [
            RawPortSample(port: 3000, process: nodeListener, cpuPercent: 4.0),
            RawPortSample(port: 9222, process: chromeMain, cpuPercent: 2.0),
            RawPortSample(port: 6379, process: redisServer, cpuPercent: 1.0)
        ],
        allProcessSamples: [
            RawProcessSample(process: nodeListener, cpuPercent: 4.0),
            RawProcessSample(process: vitestWorker, cpuPercent: 3.0),
            RawProcessSample(process: chromeMain, cpuPercent: 2.0),
            RawProcessSample(process: chromeHelper, cpuPercent: 1.5),
            RawProcessSample(process: redisServer, cpuPercent: 1.0)
        ]
    )

    let store = RuntimeStore(
        preferencesStore: InMemoryLayoutPrefsStore(),
        portProbe: probe,
        currentUIDProvider: { 501 }
    )
    store.setConsoleWindowOpen(true)

    let stacks: [ComposeStack] = [
        ComposeStack(
            projectName: "my-saas",
            workingDirectory: canonicalProject,
            status: .running,
            services: [
                ComposeServiceInstance(containerID: "c-db", serviceName: "db", state: "running", publishedPorts: [5432])
            ]
        ),
        ComposeStack(
            projectName: "standalone-infra",
            workingDirectory: "/",
            status: .running,
            services: [
                ComposeServiceInstance(containerID: "c-mailhog", serviceName: "mailhog", state: "running", publishedPorts: [8025])
            ]
        )
    ]
    let composePorts: [ListeningPort] = [
        ListeningPort(
            id: "compose:5432:c-db:db",
            port: 5432,
            pid: 0,
            processName: "db (compose)",
            workingDirectory: canonicalProject,
            rootWorkingDirectory: canonicalProject,
            tier: .workspaceOwned,
            source: .composeService,
            composeProjectName: "my-saas",
            composeServiceName: "db",
            isRestartable: false
        )
    ]
    await store.applyComposeSnapshot(stacks: stacks, ports: composePorts, daemonOnline: true)

    let layout = store.runtimeLayout
    #expect(layout.projects.map(\.title) == ["my-saas"])

    let mySaas = try #require(layout.projects.first)
    #expect(mySaas.id == .project(folderPath: canonicalProject))
    #expect(mySaas.kind == .project)
    #expect(mySaas.ports.map(\.port) == [3000, 5432])
    #expect(mySaas.processes.map(\.pid).sorted() == [1001, 1002])
    #expect(mySaas.containers.map(\.serviceName) == ["db"])

    // Other groups sorted by title: Google Chrome, redis-server, standalone-infra
    #expect(layout.other.map(\.title) == ["Google Chrome", "redis-server", "standalone-infra"])

    let chromeGroup = try #require(layout.other.first { $0.title == "Google Chrome" })
    #expect(chromeGroup.kind == .app)
    #expect(chromeGroup.id == RuntimeGroupID(rawValue: "app:/Applications/Google Chrome.app"))
    #expect(chromeGroup.ports.map(\.port) == [9222])
    #expect(chromeGroup.processes.map(\.pid).sorted() == [2001, 2002])

    let redisGroup = try #require(layout.other.first { $0.title == "redis-server" })
    #expect(redisGroup.kind == .app)
    #expect(redisGroup.id == .appName("redis-server"))
    #expect(redisGroup.ports.map(\.port) == [6379])
    #expect(redisGroup.processes.map(\.pid) == [3001])

    let standaloneCompose = try #require(layout.other.first { $0.title == "standalone-infra" })
    #expect(standaloneCompose.kind == .compose)
    #expect(standaloneCompose.id == .compose(projectName: "standalone-infra"))
    #expect(standaloneCompose.containers.map(\.serviceName) == ["mailhog"])
}

@MainActor
@Test func runtimeStoreExpansionDefaultsPersistenceOverrideRemovalAndSearchAutoExpand() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-expansion-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let prefsURL = tempDir.appendingPathComponent("prefs.json")
    let prefsStore = PreferencesStore(jsonFileURL: prefsURL)
    let store = RuntimeStore(preferencesStore: prefsStore)

    let projectID = RuntimeGroupID.project(folderPath: "/tmp/my-saas")
    let appID = RuntimeGroupID.app(bundlePath: "/Applications/Google Chrome.app")
    let composeID = RuntimeGroupID.compose(projectName: "infra")

    // Defaults: project expanded, app/compose collapsed
    #expect(store.isGroupExpanded(projectID, kind: .project) == true)
    #expect(store.isGroupExpanded(appID, kind: .app) == false)
    #expect(store.isGroupExpanded(composeID, kind: .compose) == false)
    #expect(store.preferences.groupExpansionOverrides.isEmpty)

    // Toggle project -> collapsed, persisted to PreferencesStore
    store.toggleGroup(projectID, kind: .project)
    #expect(store.isGroupExpanded(projectID, kind: .project) == false)
    #expect(store.preferences.groupExpansionOverrides[projectID.rawValue] == false)
    #expect(prefsStore.load().groupExpansionOverrides[projectID.rawValue] == false)

    // Toggle app -> expanded, persisted
    store.toggleGroup(appID, kind: .app)
    #expect(store.isGroupExpanded(appID, kind: .app) == true)
    #expect(prefsStore.load().groupExpansionOverrides[appID.rawValue] == true)

    // Setting back to default removes override entry
    store.setGroupExpanded(projectID, true)
    #expect(store.preferences.groupExpansionOverrides[projectID.rawValue] == nil)
    #expect(prefsStore.load().groupExpansionOverrides[projectID.rawValue] == nil)

    // Toggle app back to collapsed removes override entry
    store.toggleGroup(appID, kind: .app)
    #expect(store.isGroupExpanded(appID, kind: .app) == false)
    #expect(store.preferences.groupExpansionOverrides[appID.rawValue] == nil)

    // effectiveExpansion: collapsed group auto-expands during active matching query without altering stored override
    store.setGroupExpanded(projectID, false)
    #expect(store.effectiveExpansion(for: projectID, kind: .project, hasMatches: true, queryActive: true) == true)
    #expect(store.effectiveExpansion(for: appID, kind: .app, hasMatches: true, queryActive: true) == true)
    #expect(store.effectiveExpansion(for: appID, kind: .app, hasMatches: false, queryActive: true) == false)

    // Clearing query restores stored collapsed state without modifying overrides
    #expect(store.effectiveExpansion(for: projectID, kind: .project, hasMatches: true, queryActive: false) == false)
    #expect(store.effectiveExpansion(for: appID, kind: .app, hasMatches: true, queryActive: false) == false)
    #expect(store.preferences.groupExpansionOverrides[projectID.rawValue] == false)
    #expect(store.preferences.groupExpansionOverrides[appID.rawValue] == nil)
}

@MainActor
@Test func surfaceLayoutProjectionsFilterSearchSortWithinGroupsAndShareExpansionState() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-surfaces-\(UUID().uuidString)", isDirectory: true)
    let projectDir = tempBase.appendingPathComponent("my-saas", isDirectory: true)
    try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let canonicalProject = CanonicalPath.resolve(projectDir.path)

    let apiProc = RawProcessInfo(
        pid: 101,
        ppid: 1,
        pgid: 101,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: canonicalProject,
        commandLine: "node api.js"
    )
    let chromeMain = RawProcessInfo(
        pid: 201,
        ppid: 1,
        pgid: 201,
        uid: 501,
        name: "Google Chrome",
        executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        workingDirectory: "/"
    )
    let chromeHelper = RawProcessInfo(
        pid: 202,
        ppid: 201,
        pgid: 201,
        uid: 501,
        name: "Google Chrome Helper",
        executablePath: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/130/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper",
        workingDirectory: "/"
    )
    let redisProc = RawProcessInfo(
        pid: 301,
        ppid: 1,
        pgid: 301,
        uid: 501,
        name: "redis-server",
        executablePath: "/opt/homebrew/bin/redis-server",
        workingDirectory: "/"
    )

    let probe = StubLayoutPortProbe(
        listenerSamples: [
            RawPortSample(port: 3000, process: apiProc, cpuPercent: 5.0),
            RawPortSample(port: 9222, process: chromeMain, cpuPercent: 2.0),
            RawPortSample(port: 6379, process: redisProc, cpuPercent: 1.0)
        ],
        allProcessSamples: [
            RawProcessSample(process: apiProc, cpuPercent: 5.0),
            RawProcessSample(process: chromeMain, cpuPercent: 2.0),
            RawProcessSample(process: chromeHelper, cpuPercent: 8.0),
            RawProcessSample(process: redisProc, cpuPercent: 1.0)
        ]
    )

    let store = RuntimeStore(
        preferencesStore: InMemoryLayoutPrefsStore(),
        portProbe: probe,
        currentUIDProvider: { 501 }
    )
    store.setConsoleWindowOpen(true)
    await store.refreshNow()

    // 1. Menu bar layout: projects first, then Other (ports only), filtered by searchQuery
    store.searchQuery = "6379"
    let menuFiltered = store.menuBarRuntimeLayout
    #expect(menuFiltered.projects.isEmpty)
    #expect(menuFiltered.other.map(\.title) == ["redis-server"])
    let redisMenuGroup = try #require(menuFiltered.other.first)
    #expect(redisMenuGroup.ports.map(\.port) == [6379])
    #expect(store.effectiveExpansion(for: redisMenuGroup.id, kind: redisMenuGroup.kind, hasMatches: true, queryActive: true) == true)
    store.searchQuery = ""
    #expect(store.effectiveExpansion(for: redisMenuGroup.id, kind: redisMenuGroup.kind, hasMatches: true, queryActive: false) == false)

    // 2. Desktop console layout: Dev tab shows my-saas; DB tab shows redis-server; Other tab shows listening Google Chrome (pid 201) and excludes non-listening Chrome Helper (pid 202)
    store.consoleTab = .dev
    store.consoleSortOrder = .cpu
    let devConsole = store.consoleRuntimeLayout
    #expect(devConsole.projects.map(\.title) == ["my-saas"])
    #expect(devConsole.other.isEmpty)

    store.consoleTab = .databases
    let dbConsole = store.consoleRuntimeLayout
    #expect(dbConsole.projects.isEmpty)
    #expect(dbConsole.other.map(\.title) == ["redis-server"])

    store.consoleTab = .other
    let otherConsole = store.consoleRuntimeLayout
    #expect(otherConsole.projects.isEmpty)
    #expect(otherConsole.other.map(\.title) == ["Google Chrome"])
    let chromeGroup = try #require(otherConsole.other.first { $0.title == "Google Chrome" })
    #expect(chromeGroup.processes.map(\.pid) == [201])

    // 3. Console search reveals matching Chrome port in Other tab and restores collapsed state on clear
    store.consoleSearchQuery = "9222"
    let consoleSearch = store.consoleRuntimeLayout
    #expect(consoleSearch.projects.isEmpty)
    #expect(consoleSearch.other.map(\.title) == ["Google Chrome"])
    #expect(store.effectiveExpansion(for: chromeGroup.id, kind: .app, hasMatches: true, queryActive: true) == true)
    store.consoleSearchQuery = ""
    #expect(store.effectiveExpansion(for: chromeGroup.id, kind: .app, hasMatches: true, queryActive: false) == false)
}

@Test func runtimeGroupConsoleSidebarItemsAndFlatteningPredicate() {
    let proc1 = SystemProcess(pid: 101, ppid: 1, pgid: 101, uid: 501, name: "node")
    let proc2 = SystemProcess(pid: 102, ppid: 1, pgid: 102, uid: 501, name: "vite")
    let container1 = ConsoleSidebarContainerItem(
        containerID: "c-db",
        projectName: "saas",
        serviceName: "db",
        state: "running",
        publishedPorts: [5432],
        workingDirectory: "/tmp/saas"
    )
    let container2 = ConsoleSidebarContainerItem(
        containerID: "c-redis",
        projectName: "saas",
        serviceName: "redis",
        state: "running",
        publishedPorts: [6379],
        workingDirectory: "/tmp/saas"
    )

    let emptyGroup = RuntimeGroup(
        id: .project(folderPath: "/tmp/empty"),
        kind: .project,
        title: "empty"
    )
    #expect(emptyGroup.consoleItemCount == 0)
    #expect(emptyGroup.consoleSidebarItems.isEmpty)
    #expect(emptyGroup.shouldFlattenInConsoleSidebar == false)

    let singleProcessGroup = RuntimeGroup(
        id: .project(folderPath: "/tmp/one-proc"),
        kind: .project,
        title: "one-proc",
        processes: [proc1]
    )
    #expect(singleProcessGroup.consoleItemCount == 1)
    #expect(singleProcessGroup.consoleSidebarItems == [.hostProcess(pid: 101)])
    #expect(singleProcessGroup.shouldFlattenInConsoleSidebar == true)

    let singleContainerGroup = RuntimeGroup(
        id: .compose(projectName: "saas"),
        kind: .compose,
        title: "saas",
        containers: [container1]
    )
    #expect(singleContainerGroup.consoleItemCount == 1)
    #expect(singleContainerGroup.consoleSidebarItems == [.container(containerID: "c-db", projectName: "saas", serviceName: "db")])
    #expect(singleContainerGroup.shouldFlattenInConsoleSidebar == true)

    let multiProcessGroup = RuntimeGroup(
        id: .appName("node"),
        kind: .app,
        title: "node",
        processes: [proc1, proc2]
    )
    #expect(multiProcessGroup.consoleItemCount == 2)
    #expect(multiProcessGroup.consoleSidebarItems == [.hostProcess(pid: 101), .hostProcess(pid: 102)])
    #expect(multiProcessGroup.shouldFlattenInConsoleSidebar == false)

    let multiContainerGroup = RuntimeGroup(
        id: .compose(projectName: "saas"),
        kind: .compose,
        title: "saas",
        containers: [container1, container2]
    )
    #expect(multiContainerGroup.consoleItemCount == 2)
    #expect(multiContainerGroup.consoleSidebarItems == [
        .container(containerID: "c-db", projectName: "saas", serviceName: "db"),
        .container(containerID: "c-redis", projectName: "saas", serviceName: "redis")
    ])
    #expect(multiContainerGroup.shouldFlattenInConsoleSidebar == false)

    let mixedGroup = RuntimeGroup(
        id: .project(folderPath: "/tmp/saas"),
        kind: .project,
        title: "saas",
        processes: [proc1],
        containers: [container1]
    )
    #expect(mixedGroup.consoleItemCount == 2)
    #expect(mixedGroup.consoleSidebarItems == [
        .container(containerID: "c-db", projectName: "saas", serviceName: "db"),
        .hostProcess(pid: 101)
    ])
    #expect(mixedGroup.shouldFlattenInConsoleSidebar == false)
}
