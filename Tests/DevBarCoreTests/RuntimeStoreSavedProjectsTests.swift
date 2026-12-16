import Foundation
import os
import Testing
@testable import DevBarCore

@MainActor
@Test func runtimeStoreSavedProjectCRUDPromotionAndMprocsRoundTrip() throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-saved-crud-\(UUID().uuidString)", isDirectory: true)
    let webDir = tempBase.appendingPathComponent("web", isDirectory: true)
    let apiDir = tempBase.appendingPathComponent("api", isDirectory: true)
    try FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: apiDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let prefsURL = tempBase.appendingPathComponent("prefs.json")
    let prefsStore = PreferencesStore(jsonFileURL: prefsURL)
    let store = RuntimeStore(preferencesStore: prefsStore)

    // 1. Create multi-folder Saved Project
    let webProc = SavedProjectProcess(name: "web", command: "pnpm dev", workingDirectory: webDir.path, port: 5173)
    let apiProc = SavedProjectProcess(name: "api", command: "uvicorn main:app", workingDirectory: apiDir.path, port: 8000)
    let created = store.createSavedProject(name: "My SaaS", processes: [webProc, apiProc])
    #expect(store.savedProjects.count == 1)
    #expect(prefsStore.load().savedProjects.first?.name == "My SaaS")
    #expect(prefsStore.load().savedProjects.first?.processes.count == 2)

    // 2. Rename & update
    var edited = created
    edited.name = "My SaaS v2"
    store.updateSavedProject(edited)
    #expect(store.savedProjects.first?.name == "My SaaS v2")

    // 3. Export & Import mprocs.yaml
    let mprocsURL = tempBase.appendingPathComponent("mprocs.yaml")
    try store.exportSavedProject(id: created.id, toMprocsURL: mprocsURL)
    let imported = try store.importSavedProject(fromMprocsURL: mprocsURL, projectName: "Imported SaaS")
    #expect(store.savedProjects.count == 2)
    #expect(imported.name == "Imported SaaS")
    #expect(imported.processes.count == 2)

    // 4. Save live port as project + add history row to existing project
    let workerPort = ListeningPort(
        port: 9001,
        pid: 1234,
        processName: "python3",
        workingDirectory: apiDir.path,
        rootCommand: "python3 worker.py",
        rootWorkingDirectory: apiDir.path,
        tier: .unattachedDev
    )
    let promoted = store.savePortAsProject(workerPort, name: "Worker Only")
    #expect(promoted.processes.count == 1)
    #expect(promoted.processes.first?.port == 9001)

    let extraHistory = HistoryRowProjection(
        id: "extra",
        port: 7070,
        processName: "node",
        command: "node metrics.js",
        workingDirectory: webDir.path,
        isDocker: false,
        isRunning: false,
        lastSeenAt: Date()
    )
    store.addHistoryRow(extraHistory, toProjectID: created.id)
    let updatedCreated = try #require(store.savedProjects.first { $0.id == created.id })
    #expect(updatedCreated.processes.count == 3)

    // 5. Delete saved project
    store.deleteSavedProject(id: imported.id)
    store.deleteSavedProject(id: promoted.id)
    #expect(store.savedProjects.map(\.id) == [created.id])

    // 6. Survives reload
    let reloadedStore = RuntimeStore(preferencesStore: prefsStore)
    #expect(reloadedStore.savedProjects.count == 1)
    #expect(reloadedStore.savedProjects.first?.processes.count == 3)
}

@MainActor
@Test func runtimeStoreSavedProjectBatchAndPerProcessSupervisionAndExternalMatching() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-saved-sup-\(UUID().uuidString)", isDirectory: true)
    let webDir = tempBase.appendingPathComponent("web", isDirectory: true)
    let apiDir = tempBase.appendingPathComponent("api", isDirectory: true)
    try FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: apiDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    // Allocate two free ephemeral ports by briefly binding and closing
    func allocateFreePort() throws -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: "Test", code: 1) }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else { throw NSError(domain: "Test", code: 2) }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        guard nameRes == 0 else { throw NSError(domain: "Test", code: 3) }
        return UInt16(bigEndian: addr.sin_port)
    }

    let webPort = try allocateFreePort()
    let apiPort = try allocateFreePort()

    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let probe = PortProbe()
    let supervisor = ProcessSupervisor(portProbe: probe, shellPathOverride: "/bin/zsh", shellFlag: "-lc")
    let store = RuntimeStore(
        preferencesStore: prefsStore,
        portProbe: probe,
        supervisor: supervisor
    )

    let webCmd = "/usr/bin/python3 -u -c \"import socket, time; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(('127.0.0.1', \(webPort))); s.listen(5); time.sleep(30)\""
    let apiCmd = "/usr/bin/python3 -u -c \"import socket, time; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(('127.0.0.1', \(apiPort))); s.listen(5); time.sleep(30)\""

    let webProc = SavedProjectProcess(name: "web", command: webCmd, workingDirectory: webDir.path, port: webPort)
    let apiProc = SavedProjectProcess(name: "api", command: apiCmd, workingDirectory: apiDir.path, port: apiPort)
    let project = store.createSavedProject(name: "Workspace", processes: [webProc, apiProc])

    // 1. Start single process (web)
    await store.startSavedProcess(webProc)
    for _ in 0..<30 {
        await store.refreshNow()
        if store.matchingLivePort(for: webProc) != nil { break }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    let liveWeb = try #require(store.matchingLivePort(for: webProc))
    #expect(liveWeb.port == webPort)
    #expect(store.matchingLivePort(for: apiProc) == nil)
    // Owned live port must NOT appear in History
    #expect(!store.popoverProjection.historyItems.contains { $0.port == webPort })

    // 2. Restart single process (web) -> new PID
    let oldPID = liveWeb.pid
    await store.restartSavedProcess(webProc)
    for _ in 0..<30 {
        await store.refreshNow()
        if let found = store.matchingLivePort(for: webProc), found.pid != oldPID { break }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    let restartedWeb = try #require(store.matchingLivePort(for: webProc))
    #expect(restartedWeb.pid != oldPID)

    // 3. Start All -> launches api while keeping web running
    await store.startProject(id: project.id)
    for _ in 0..<30 {
        await store.refreshNow()
        if store.matchingLivePort(for: apiProc) != nil { break }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    let projProjection = try #require(store.popoverProjection.savedProjects.first { $0.id == project.id })
    #expect(projProjection.runningCount == 2)

    // 4. Stop single process (web) -> api remains running
    await store.stopSavedProcess(webProc)
    await store.refreshNow()
    #expect(store.matchingLivePort(for: webProc) == nil)
    #expect(store.matchingLivePort(for: apiProc) != nil)

    // 5. Stop All -> stops api too
    await store.stopProject(id: project.id)
    await store.refreshNow()
    #expect(store.matchingLivePort(for: webProc) == nil)
    #expect(store.matchingLivePort(for: apiProc) == nil)

    // 6. Externally started process matches Saved Project process
    let extProcess = Process()
    extProcess.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    extProcess.arguments = ["-u", "-c", "import socket, time; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(('127.0.0.1', \(webPort))); s.listen(5); time.sleep(30)"]
    extProcess.currentDirectoryURL = webDir
    try extProcess.run()
    defer {
        if extProcess.isRunning { extProcess.terminate() }
    }

    for _ in 0..<30 {
        await store.refreshNow()
        if store.matchingLivePort(for: webProc) != nil { break }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    let matchedExt = try #require(store.matchingLivePort(for: webProc))
    #expect(matchedExt.pid == extProcess.processIdentifier)
    #expect(!store.popoverProjection.historyItems.contains { $0.port == webPort })

    extProcess.terminate()
    extProcess.waitUntilExit()
}

@MainActor
@Test func runtimeStoreProjectOrganizationMoveReorderRemoveAndAddHostProcessesDeduplicates() throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-saved-org-\(UUID().uuidString)", isDirectory: true)
    let webDir = tempBase.appendingPathComponent("web", isDirectory: true)
    let apiDir = tempBase.appendingPathComponent("api", isDirectory: true)
    let workerDir = tempBase.appendingPathComponent("worker", isDirectory: true)
    try FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: apiDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: workerDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let prefsURL = tempBase.appendingPathComponent("prefs.json")
    let prefsStore = PreferencesStore(jsonFileURL: prefsURL)
    let store = RuntimeStore(preferencesStore: prefsStore)

    let procA = SavedProjectProcess(name: "web", command: "pnpm dev", workingDirectory: webDir.path, port: 5173)
    let procB = SavedProjectProcess(name: "api", command: "uvicorn main:app", workingDirectory: apiDir.path, port: 8000)
    let procC = SavedProjectProcess(name: "worker", command: "python3 worker.py", workingDirectory: workerDir.path, port: nil)

    let projA = store.createSavedProject(name: "Alpha", processes: [procA, procB, procC])
    let projB = store.createSavedProject(name: "Beta", processes: [])

    // 1. Reorder within Alpha: move procC before procA -> [procC, procA, procB]
    store.reorderSavedProcess(id: procC.id, inProjectID: projA.id, beforeProcessID: procA.id)
    var updatedA = try #require(store.savedProjects.first { $0.id == projA.id })
    #expect(updatedA.processes.map(\.id) == [procC.id, procA.id, procB.id])

    // Reorder procC to end (beforeProcessID: nil) -> [procA, procB, procC]
    store.reorderSavedProcess(id: procC.id, inProjectID: projA.id, beforeProcessID: nil)
    updatedA = try #require(store.savedProjects.first { $0.id == projA.id })
    #expect(updatedA.processes.map(\.id) == [procA.id, procB.id, procC.id])

    // 2. Move procB and procC from Alpha to Beta (selection follows moved item)
    store.selectedConsoleItems = [
        .savedProcess(projectID: projA.id, processID: procB.id)
    ]
    store.moveSavedProcesses(
        [
            ConsoleSidebarItem.savedProcess(projectID: projA.id, processID: procB.id),
            ConsoleSidebarItem.savedProcess(projectID: projA.id, processID: procC.id)
        ],
        toProjectID: projB.id
    )
    updatedA = try #require(store.savedProjects.first { $0.id == projA.id })
    var updatedB = try #require(store.savedProjects.first { $0.id == projB.id })
    #expect(updatedA.processes.map(\.id) == [procA.id])
    #expect(updatedB.processes.map(\.id) == [procB.id, procC.id])
    #expect(store.selectedConsoleItems == [.savedProcess(projectID: projB.id, processID: procB.id)])

    // 3. addHostProcesses deduplicates existing and in-batch duplicates
    let hostWebDup = SystemProcess(
        pid: 901,
        name: "node",
        commandLine: "  pnpm   dev ",
        workingDirectory: webDir.path,
        listeningPorts: [5173]
    )
    let hostAdmin = SystemProcess(
        pid: 902,
        name: "admin",
        commandLine: "npm run admin",
        workingDirectory: webDir.path,
        listeningPorts: [4000]
    )
    let hostAdminDup = SystemProcess(
        pid: 903,
        name: "admin",
        commandLine: "npm run admin",
        workingDirectory: webDir.path,
        listeningPorts: [4000]
    )
    store.addHostProcesses([hostWebDup, hostAdmin, hostAdminDup], toProjectID: projA.id)
    updatedA = try #require(store.savedProjects.first { $0.id == projA.id })
    #expect(updatedA.processes.count == 2)
    #expect(updatedA.processes.map(\.name) == ["web", "admin"])

    // 4. createSavedProject(fromHostProcesses:)
    let createdFromHost = store.createSavedProject(fromHostProcesses: [hostAdmin, hostAdminDup], name: "Gamma")
    #expect(createdFromHost.name == "Gamma")
    #expect(createdFromHost.processes.count == 1)

    // 5. consoleSavedProjects filters by consoleSearchQuery
    store.consoleSearchQuery = "uvicorn"
    #expect(store.consoleSavedProjects.map(\.project.id) == [projB.id])
    #expect(store.consoleSavedProjects.first?.processes.map(\.process.id) == [procB.id])
    store.consoleSearchQuery = ""

    // 6. removeSavedProcesses removes from parent project and clears selection
    store.selectedConsoleItems = [.savedProcess(projectID: projB.id, processID: procB.id)]
    store.removeSavedProcesses([.savedProcess(projectID: projB.id, processID: procB.id)])
    updatedB = try #require(store.savedProjects.first { $0.id == projB.id })
    #expect(updatedB.processes.map(\.id) == [procC.id])
    #expect(store.selectedConsoleItems.isEmpty)

    // Persisted reload check
    let reloaded = RuntimeStore(preferencesStore: prefsStore)
    #expect(reloaded.savedProjects.first { $0.id == projA.id }?.processes.count == 2)
    #expect(reloaded.savedProjects.first { $0.id == projB.id }?.processes.map(\.id) == [procC.id])
}

private final class SavedProjectsTestPortProbe: PortProbing, @unchecked Sendable {
    var listenerSamples: [RawPortSample] = []
    var allProcessSamples: [RawProcessSample] = []

    func scanListeners() -> [RawPortSample] { listenerSamples }

    func inspectProcess(pid: Int32) -> RawProcessInfo? {
        allProcessSamples.first { $0.process.pid == pid }?.process
            ?? listenerSamples.first { $0.process.pid == pid }?.process
    }

    func scanAllProcesses() -> [RawProcessSample] { allProcessSamples }

    func inspectOpenFiles(pid: Int32) -> [ProcessOpenFile] { [] }
}

@MainActor
@Test func runtimeStoreSavedProjectDeduplicationPortlessMatchingAndSelectionHandoff() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-saved-dedup-\(UUID().uuidString)", isDirectory: true)
    let webDir = tempBase.appendingPathComponent("web", isDirectory: true)
    let workerDir = tempBase.appendingPathComponent("worker", isDirectory: true)
    try FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: workerDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let probe = SavedProjectsTestPortProbe()
    probe.listenerSamples = [
        RawPortSample(
            port: 3000,
            process: RawProcessInfo(
                pid: 2001,
                ppid: 1,
                pgid: 2001,
                uid: 501,
                name: "node",
                workingDirectory: webDir.path,
                commandLine: "pnpm dev"
            ),
            cpuPercent: 3.0
        ),
        RawPortSample(
            port: 4000,
            process: RawProcessInfo(
                pid: 2002,
                ppid: 1,
                pgid: 2002,
                uid: 501,
                name: "pnpm",
                workingDirectory: webDir.path,
                commandLine: "pnpm admin"
            ),
            cpuPercent: 2.0
        )
    ]
    probe.allProcessSamples = [
        RawProcessSample(
            process: RawProcessInfo(
                pid: 2001,
                ppid: 1,
                pgid: 2001,
                uid: 501,
                name: "node",
                workingDirectory: webDir.path,
                commandLine: "pnpm dev"
            ),
            cpuPercent: 3.0
        ),
        RawProcessSample(
            process: RawProcessInfo(
                pid: 2002,
                ppid: 1,
                pgid: 2002,
                uid: 501,
                name: "pnpm",
                workingDirectory: webDir.path,
                commandLine: "pnpm admin"
            ),
            cpuPercent: 2.0
        ),
        // Portless external live process
        RawProcessSample(
            process: RawProcessInfo(
                pid: 2003,
                ppid: 1,
                pgid: 2003,
                uid: 501,
                name: "python3",
                workingDirectory: workerDir.path,
                commandLine: "python3 worker.py"
            ),
            cpuPercent: 1.5
        )
    ]

    let prefsURL = tempBase.appendingPathComponent("prefs.json")
    let prefsStore = PreferencesStore(jsonFileURL: prefsURL)
    let store = RuntimeStore(
        preferencesStore: prefsStore,
        portProbe: probe,
        currentUIDProvider: { 501 }
    )
    store.setConsoleWindowOpen(true)
    store.consoleTab = .dev
    await store.refreshNow()

    // Before saving: webDir has 2 listening processes in projects; portless unsupervised python3 (pid 2003) is excluded from consoleRuntimeLayout
    #expect(store.consoleRuntimeLayout.projects.count == 1)
    let initialWebGroup = try #require(store.consoleRuntimeLayout.projects.first { $0.title == "web" })
    #expect(initialWebGroup.processes.map(\.pid).sorted() == [2001, 2002])
    #expect(initialWebGroup.shouldFlattenInConsoleSidebar == false)
    #expect(store.consoleRuntimeLayout.other.flatMap(\.processes).contains { $0.pid == 2003 } == false)

    // 1. Save one process from webDir (pid 2001) while it is selected -> transitions selection and leaves only 2002 in webDir (which now flattens)
    let proc2001 = try #require(store.resolveHostProcess(pid: 2001))
    store.selectedConsoleItems = [.hostProcess(pid: 2001)]
    let savedWeb = store.createSavedProject(fromHostProcesses: [proc2001], name: "Web")
    let saved2001ID = try #require(savedWeb.processes.first?.id)

    #expect(store.selectedConsoleItems == [.savedProcess(projectID: savedWeb.id, processID: saved2001ID)])
    #expect(store.consoleSavedProjects.first?.processes.first?.isRunning == true)

    let webGroupAfterOne = try #require(store.consoleRuntimeLayout.projects.first { $0.title == "web" })
    #expect(webGroupAfterOne.processes.map(\.pid) == [2002])
    #expect(webGroupAfterOne.shouldFlattenInConsoleSidebar == true)

    // 2. Add the remaining process in webDir (pid 2002) -> webDir disappears completely from consoleRuntimeLayout.projects
    let proc2002 = try #require(store.resolveHostProcess(pid: 2002))
    store.selectedConsoleItems = [.hostProcess(pid: 2002)]
    store.addHostProcesses([proc2002], toProjectID: savedWeb.id)
    let saved2002ID = try #require(store.savedProjects.first { $0.id == savedWeb.id }?.processes.last?.id)

    #expect(store.selectedConsoleItems == [.savedProcess(projectID: savedWeb.id, processID: saved2002ID)])
    #expect(store.consoleRuntimeLayout.projects.contains { $0.title == "web" } == false)

    // 3. Save portless external live process (pid 2003) -> marked running in consoleSavedProjects, resolves ConsoleTarget.hostProcess(pid: 2003), omitted from consoleRuntimeLayout
    let proc2003 = try #require(store.resolveHostProcess(pid: 2003))
    let savedWorker = store.createSavedProject(fromHostProcesses: [proc2003], name: "Worker")
    let saved2003ID = try #require(savedWorker.processes.first?.id)
    let workerProjection = try #require(store.consoleSavedProjects.first { $0.project.id == savedWorker.id })
    #expect(workerProjection.processes.first?.isRunning == true)
    #expect(workerProjection.processes.first?.liveProcess?.pid == 2003)
    #expect(store.consoleRuntimeLayout.other.flatMap(\.processes).contains { $0.pid == 2003 } == false)

    store.selectedConsoleItems = [.savedProcess(projectID: savedWorker.id, processID: saved2003ID)]
    #expect(store.selectedConsoleTarget == .hostProcess(pid: 2003))

    // 4. selectSavedProject(_:additive:) and consoleSavedProjectSelectionState(_:)
    let webProjection = try #require(store.consoleSavedProjects.first { $0.project.id == savedWeb.id })
    store.selectSavedProject(webProjection)
    #expect(store.consoleSavedProjectSelectionState(webProjection) == .all)
    #expect(store.selectedConsoleItems == Set([
        .savedProcess(projectID: savedWeb.id, processID: saved2001ID),
        .savedProcess(projectID: savedWeb.id, processID: saved2002ID)
    ]))

    // Additive toggle off when .all -> .none
    store.selectSavedProject(webProjection, additive: true)
    #expect(store.consoleSavedProjectSelectionState(webProjection) == .none)

    // Partial selection state
    store.selectedConsoleItems = [.savedProcess(projectID: savedWeb.id, processID: saved2001ID)]
    #expect(store.consoleSavedProjectSelectionState(webProjection) == .partial)

    // 5. Removing a process or deleting a project restores live processes in consoleRuntimeLayout
    store.removeSavedProcesses([.savedProcess(projectID: savedWeb.id, processID: saved2001ID)])
    let webGroupAfterRemove = try #require(store.consoleRuntimeLayout.projects.first { $0.title == "web" })
    #expect(webGroupAfterRemove.processes.map(\.pid) == [2001])

    store.deleteSavedProject(id: savedWorker.id)
    #expect(store.consoleRuntimeLayout.other.flatMap(\.processes).contains { $0.pid == 2003 } == false)
}

@MainActor
@Test func runtimeStoreNpmRunParentDisplaySupervisedRelaunchAndSavedProcessNoNodeDuplicate() async throws {
    let npmCandidates = ["/opt/homebrew/bin/npm", "/usr/local/bin/npm"]
    guard let npmPath = npmCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
        return
    }
    let npmBinDir = URL(fileURLWithPath: npmPath).deletingLastPathComponent().path

    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-npm-e2e-\(UUID().uuidString)", isDirectory: true)
    let appDir = tempBase.appendingPathComponent("demo-web", isDirectory: true)
    try FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    func allocateFreePort() throws -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: "Test", code: 1) }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else { throw NSError(domain: "Test", code: 2) }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        guard nameRes == 0 else { throw NSError(domain: "Test", code: 3) }
        return UInt16(bigEndian: addr.sin_port)
    }

    let serverPort = try allocateFreePort()
    let canonicalAppDir = CanonicalPath.resolve(appDir.path)

    try """
    {
      "name": "demo-web",
      "scripts": {
        "dev": "node server.js"
      }
    }
    """.write(to: appDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)

    try """
    const http = require('http');
    const server = http.createServer((req, res) => res.end('ok'));
    server.listen(\(serverPort), '127.0.0.1', () => {
      console.log('NPM_SERVER_READY_' + \(serverPort));
    });
    """.write(to: appDir.appendingPathComponent("server.js"), atomically: true, encoding: .utf8)

    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let probe = PortProbe()
    let supervisor = ProcessSupervisor(portProbe: probe, shellPathOverride: "/bin/zsh", shellFlag: "-lc")
    let store = RuntimeStore(
        preferencesStore: prefsStore,
        portProbe: probe,
        supervisor: supervisor
    )
    store.setConsoleWindowOpen(true)
    store.consoleTab = .dev

    // Ensure supervisor can find npm/node even under minimal -lc PATH
    let savedCmd = "PATH=\"\(npmBinDir):$PATH\" npm run dev"

    // --- PART 1: External `npm run dev` displays parent process name & consolidates child node ---
    let extNpm = Process()
    extNpm.executableURL = URL(fileURLWithPath: npmPath)
    extNpm.arguments = ["run", "dev"]
    extNpm.currentDirectoryURL = appDir
    var extEnv = ProcessInfo.processInfo.environment
    extEnv["PATH"] = "\(npmBinDir):/usr/bin:/bin"
    extNpm.environment = extEnv
    extNpm.standardOutput = Pipe()
    extNpm.standardError = Pipe()
    try extNpm.run()
    defer {
        if extNpm.isRunning {
            extNpm.terminate()
            extNpm.waitUntilExit()
        }
    }

    for _ in 0..<60 {
        await store.refreshNow()
        if store.hostPorts.contains(where: { $0.port == serverPort }) { break }
        try await Task.sleep(nanoseconds: 50_000_000)
    }

    let extPort = try #require(store.hostPorts.first(where: { $0.port == serverPort }))
    #expect(extPort.processName == "npm run dev")
    #expect(extPort.rootCommand == "npm run dev")
    #expect(extPort.rootPID == extNpm.processIdentifier)

    // Popover shows parent process name, not "node"
    let popRow = try #require(store.popoverProjection.historyItems.first(where: { $0.port == serverPort }))
    #expect(popRow.processName == "npm run dev")
    #expect(popRow.command == "npm run dev")

    // Console shows ONLY the parent `npm run dev` process for this folder (no separate child `node` row)
    let demoGroup = try #require(store.consoleRuntimeLayout.projects.first { $0.folder?.folderPath == canonicalAppDir })
    #expect(demoGroup.processes.count == 1)
    let parentProc = try #require(demoGroup.processes.first)
    #expect(parentProc.pid == extNpm.processIdentifier)
    #expect(parentProc.name == "npm run dev")
    #expect(parentProc.listeningPorts == [serverPort])

    // Relaunch Supervised from Console terminates external npm+node and relaunches cleanly without crashing
    store.selectConsoleTarget(.hostProcess(pid: parentProc.pid))
    let candidate = try #require(store.relaunchCandidateForSelectedProcess)
    #expect(candidate.command == "npm run dev")

    // Use a supervisor with PATH-aware login shell (-lic) or override workspace command so npm is on PATH in CI/minimal shells
    store.updatePreferences { prefs in
        prefs.setRestartCommand(savedCmd, forWorkspace: canonicalAppDir)
    }
    await store.relaunchSelectedProcessSupervised()

    for _ in 0..<60 {
        await store.refreshNow()
        if let live = store.hostPorts.first(where: { $0.port == serverPort }),
           live.rootPID != extNpm.processIdentifier {
            break
        }
        try await Task.sleep(nanoseconds: 50_000_000)
    }

    let relaunchedPort = try #require(store.hostPorts.first(where: { $0.port == serverPort }))
    #expect(relaunchedPort.rootPID != extNpm.processIdentifier)
    // Still ONLY ONE process in Console for demo-web (no duplicate `node` row)
    let demoGroupAfterRelaunch = try #require(store.consoleRuntimeLayout.projects.first { $0.folder?.folderPath == canonicalAppDir })
    #expect(demoGroupAfterRelaunch.processes.count == 1)
    #expect(demoGroupAfterRelaunch.processes.first?.isSupervised == true)
    #expect(demoGroupAfterRelaunch.processes.first?.name == "npm run dev")
    #expect(demoGroupAfterRelaunch.processes.first?.listeningPorts == [serverPort])

    await store.terminateSelectedProcess()
    for _ in 0..<40 {
        await store.refreshNow()
        if !store.hostPorts.contains(where: { $0.port == serverPort }) { break }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    #expect(!store.hostPorts.contains(where: { $0.port == serverPort }))

    // Clear override before Part 2
    store.updatePreferences { prefs in
        prefs.setRestartCommand(nil, forWorkspace: canonicalAppDir)
    }

    // --- PART 2: Start a Saved Project process by parent script (`port: nil`) -> NO duplicate `node` process ---
    let savedProc = SavedProjectProcess(
        name: "demo-dev",
        command: savedCmd,
        workingDirectory: canonicalAppDir,
        port: nil
    )
    let project = store.createSavedProject(name: "Demo Web", processes: [savedProc])
    await store.startSavedProcess(savedProc)

    for _ in 0..<60 {
        await store.refreshNow()
        if store.matchingLivePort(for: savedProc)?.port == serverPort { break }
        try await Task.sleep(nanoseconds: 50_000_000)
    }

    let liveSavedPort = try #require(store.matchingLivePort(for: savedProc))
    #expect(liveSavedPort.port == serverPort)

    // Saved project shows as running, and NEITHER Console NOR Popover shows a duplicate `node` or `npm` process
    let savedProj = try #require(store.consoleSavedProjects.first { $0.project.id == project.id })
    #expect(savedProj.runningCount == 1)
    #expect(savedProj.processes.first?.livePort?.port == serverPort)

    let allOtherConsoleProcs = store.consoleRuntimeLayout.projects.flatMap(\.processes)
        + store.consoleRuntimeLayout.other.flatMap(\.processes)
    #expect(!allOtherConsoleProcs.contains { $0.listeningPorts.contains(serverPort) })
    #expect(!allOtherConsoleProcs.contains { $0.workingDirectory == canonicalAppDir })
    #expect(!store.popoverProjection.historyItems.contains { $0.port == serverPort })

    // Selecting the saved process streams its supervised stdout logs
    store.selectedConsoleItems = [.savedProcess(projectID: project.id, processID: savedProc.id)]
    for _ in 0..<40 {
        if store.logSession.entries.contains(where: { $0.message.contains("NPM_SERVER_READY_\(serverPort)") }) {
            break
        }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    #expect(store.logSession.entries.contains(where: { $0.message.contains("NPM_SERVER_READY_\(serverPort)") }))

    // Stop saved process cleanly terminates both npm and child node
    await store.stopSavedProcess(savedProc)
    for _ in 0..<40 {
        await store.refreshNow()
        if !store.hostPorts.contains(where: { $0.port == serverPort }) { break }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    #expect(!store.hostPorts.contains(where: { $0.port == serverPort }))
    #expect(store.matchingLivePort(for: savedProc) == nil)
}

@MainActor
@Test func runtimeStoreGitSubfolderNvmNpmRunStartPreservesSubfolderCwdAndNodeVersion() async throws {
    // Prefer an actual `.nvm` Node v16 install if present on this machine to mirror real multi-version setups
    let home = NSHomeDirectory()
    let nvmVersionsDir = "\(home)/.nvm/versions/node"
    var selectedNpmPath: String?
    var expectedNodeVersionPrefix: String?
    if let entries = try? FileManager.default.contentsOfDirectory(atPath: nvmVersionsDir).sorted() {
        let preferred = entries.first(where: { $0.hasPrefix("v16.") }) ?? entries.first
        if let ver = preferred {
            let candidate = "\(nvmVersionsDir)/\(ver)/bin/npm"
            if FileManager.default.isExecutableFile(atPath: candidate) {
                selectedNpmPath = candidate
                expectedNodeVersionPrefix = ver
            }
        }
    }
    guard let nvmNpmPath = selectedNpmPath, let expectedVer = expectedNodeVersionPrefix else {
        return
    }
    let nvmBinDir = URL(fileURLWithPath: nvmNpmPath).deletingLastPathComponent().path

    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-mentor-dmg-\(UUID().uuidString)", isDirectory: true)
    let repoDir = tempBase.appendingPathComponent("mentor-dmg", isDirectory: true)
    let adminDir = repoDir.appendingPathComponent("admin", isDirectory: true)
    try FileManager.default.createDirectory(at: adminDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    // Initialize Git repository at `mentor-dmg` root (NOT inside `admin`)
    let gitInit = Process()
    gitInit.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    gitInit.arguments = ["init", "-q"]
    gitInit.currentDirectoryURL = repoDir
    try gitInit.run()
    gitInit.waitUntilExit()

    func allocateFreePort() throws -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: "Test", code: 1) }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else { throw NSError(domain: "Test", code: 2) }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        guard nameRes == 0 else { throw NSError(domain: "Test", code: 3) }
        return UInt16(bigEndian: addr.sin_port)
    }

    let serverPort = try allocateFreePort()
    let canonicalRepoDir = CanonicalPath.resolve(repoDir.path)
    let canonicalAdminDir = CanonicalPath.resolve(adminDir.path)

    // Put an incompatible/empty root package.json at `mentor-dmg/package.json` WITH NO `start` script,
    // proving DevBar MUST execute inside `mentor-dmg/admin` or relaunch will immediately fail!
    try """
    {
      "name": "mentor-dmg-root",
      "private": true
    }
    """.write(to: repoDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)

    try """
    {
      "name": "mentor-dmg-admin",
      "scripts": {
        "start": "node server.js"
      }
    }
    """.write(to: adminDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)

    try """
    const http = require('http');
    const server = http.createServer((req, res) => res.end('ok'));
    server.listen(\(serverPort), '127.0.0.1', () => {
      console.log('ADMIN_NODE_VER=' + process.version + ' CWD=' + process.cwd());
    });
    """.write(to: adminDir.appendingPathComponent("server.js"), atomically: true, encoding: .utf8)

    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let probe = PortProbe()
    // Use default `-lic` interactive login shell so user ~/.zshrc runs (which normally sets a newer default Node!)
    let supervisor = ProcessSupervisor(portProbe: probe, shellPathOverride: "/bin/zsh", shellFlag: "-lic")
    let store = RuntimeStore(
        preferencesStore: prefsStore,
        portProbe: probe,
        supervisor: supervisor
    )
    store.setConsoleWindowOpen(true)
    store.consoleTab = .dev

    // Launch external `/Users/.../.nvm/versions/node/<v16>/bin/npm run start` inside `mentor-dmg/admin`
    let extNpm = Process()
    extNpm.executableURL = URL(fileURLWithPath: nvmNpmPath)
    extNpm.arguments = ["run", "start"]
    extNpm.currentDirectoryURL = adminDir
    var extEnv = ProcessInfo.processInfo.environment
    extEnv["PATH"] = "\(nvmBinDir):/usr/bin:/bin"
    extNpm.environment = extEnv
    extNpm.standardOutput = Pipe()
    extNpm.standardError = Pipe()
    try extNpm.run()
    defer {
        if extNpm.isRunning {
            extNpm.terminate()
            extNpm.waitUntilExit()
        }
    }

    for _ in 0..<80 {
        await store.refreshNow()
        if store.hostPorts.contains(where: { $0.port == serverPort }) { break }
        try await Task.sleep(nanoseconds: 50_000_000)
    }

    let livePort = try #require(store.hostPorts.first(where: { $0.port == serverPort }))
    // 1. Workspace attribution still finds the parent Git repo (`mentor-dmg`),
    //    WHILE cwd is preserved as `mentor-dmg/admin` and command preserves the exact `.nvm` npm binary!
    #expect(livePort.workspaceID == canonicalRepoDir)
    #expect(livePort.rootWorkingDirectory == canonicalAdminDir)
    #expect(livePort.rootCommand == "\(nvmNpmPath) run start")
    #expect(livePort.processName == "npm run start")

    // 2. Popover & Console both show `mentor-dmg/admin` and `<nvm>/bin/npm run start`
    let popRow = try #require(store.popoverProjection.historyItems.first(where: { $0.port == serverPort }))
    #expect(popRow.workingDirectory == canonicalAdminDir)
    #expect(popRow.command == "\(nvmNpmPath) run start")

    let repoGroup = try #require(store.consoleRuntimeLayout.projects.first { $0.folder?.folderPath == canonicalRepoDir })
    #expect(repoGroup.processes.count == 1)
    let adminProc = try #require(repoGroup.processes.first)
    #expect(adminProc.workingDirectory == canonicalAdminDir)
    #expect(adminProc.commandLine == "\(nvmNpmPath) run start")

    // 3. Relaunch Supervised under `/bin/zsh -lic` succeeds in `mentor-dmg/admin` AND runs with the exact nvm Node v16!
    store.selectConsoleTarget(.hostProcess(pid: adminProc.pid))
    let candidate = try #require(store.relaunchCandidateForSelectedProcess)
    #expect(candidate.workingDirectory == canonicalAdminDir)
    #expect(candidate.command == "\(nvmNpmPath) run start")

    await store.relaunchSelectedProcessSupervised()

    for _ in 0..<80 {
        await store.refreshNow()
        if store.logSession.entries.contains(where: { $0.message.contains("ADMIN_NODE_VER=") }) {
            break
        }
        try await Task.sleep(nanoseconds: 50_000_000)
    }

    let verEntry = try #require(store.logSession.entries.first(where: { $0.message.contains("ADMIN_NODE_VER=") }))
    #expect(verEntry.message.contains("ADMIN_NODE_VER=\(expectedVer)"))
    let loggedCwd = verEntry.message.components(separatedBy: "CWD=").last.map {
        CanonicalPath.resolve($0.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    #expect(loggedCwd == canonicalAdminDir)

    // 4. Saving a process with bare `npm run start` in `mentor-dmg/admin` ALSO matches the versioned nvm process without duplicate `node` rows
    let savedAdmin = SavedProjectProcess(
        name: "admin",
        command: "npm run start",
        workingDirectory: canonicalAdminDir,
        port: nil
    )
    let savedProject = store.createSavedProject(name: "Mentor DMG", processes: [savedAdmin])
    await store.refreshNow()

    let projProjection = try #require(store.consoleSavedProjects.first { $0.project.id == savedProject.id })
    #expect(projProjection.runningCount == 1)
    #expect(projProjection.processes.first?.livePort?.port == serverPort)
    #expect(!store.consoleRuntimeLayout.projects.contains { $0.folder?.folderPath == canonicalRepoDir })
    #expect(!store.popoverProjection.historyItems.contains { $0.port == serverPort })

    await store.stopProject(id: savedProject.id)
    for _ in 0..<40 {
        await store.refreshNow()
        if !store.hostPorts.contains(where: { $0.port == serverPort }) { break }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    #expect(!store.hostPorts.contains(where: { $0.port == serverPort }))
}

@MainActor
@Test func runtimeStoreSingleProcessDraftSetupAndTransitionTracking() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-edit-transitions-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempBase, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let supervisor = ProcessSupervisor(shellPathOverride: "/bin/sh", shellFlag: "-c")
    let store = RuntimeStore(
        preferencesStore: prefsStore,
        supervisor: supervisor,
        composeService: DockerComposeService(runner: StubOfflineDockerRunner())
    )

    let web = SavedProjectProcess(name: "web", command: "sleep 30", workingDirectory: tempBase.path, port: nil)
    let api = SavedProjectProcess(name: "api", command: "sleep 30", workingDirectory: tempBase.path, port: nil)
    let project = store.createSavedProject(name: "Stack", processes: [web, api])

    // 1. Single-process and full-project editor draft handoff
    var consoleActivatedCount = 0
    store.onOpenConsoleWindow = { consoleActivatedCount += 1 }

    store.openEditSavedProcess(projectID: project.id, processID: api.id, activateConsole: true)
    #expect(consoleActivatedCount == 1)
    let singleDraft = try #require(store.activeSavedProjectDraft)
    #expect(singleDraft.existingProjectID == project.id)
    #expect(singleDraft.isSingleProcessMode)
    #expect(singleDraft.editingProcessID == api.id)
    #expect(singleDraft.processes.map(\.id) == [web.id, api.id])

    store.openEditProject(id: project.id, activateConsole: true)
    #expect(consoleActivatedCount == 2)
    let fullDraft = try #require(store.activeSavedProjectDraft)
    #expect(fullDraft.existingProjectID == project.id)
    #expect(!fullDraft.isSingleProcessMode)
    #expect(fullDraft.editingProcessID == nil)

    // 2. Start / Restart / Stop transition maps & displayState
    let startTask = Task { await store.startSavedProcess(web) }
    for _ in 0..<50 where store.savedProcessTransitions[web.id] == nil {
        await Task.yield()
    }
    #expect(store.savedProcessTransitions[web.id] == .starting)
    await startTask.value
    #expect(store.savedProcessTransitions[web.id] == nil)

    let stopTask = Task { await store.stopSavedProcess(web) }
    for _ in 0..<50 where store.savedProcessTransitions[web.id] == nil {
        await Task.yield()
    }
    #expect(store.savedProcessTransitions[web.id] == .stopping)
    await stopTask.value
    #expect(store.savedProcessTransitions[web.id] == nil)

    // 3. Batch startProject / stopProject marks project and affected processes
    let startProjTask = Task { await store.startProject(id: project.id) }
    for _ in 0..<50 where store.savedProjectTransitions[project.id] == nil {
        await Task.yield()
    }
    #expect(store.savedProjectTransitions[project.id] == .starting)
    #expect(store.savedProcessTransitions[web.id] == .starting)
    #expect(store.savedProcessTransitions[api.id] == .starting)
    await startProjTask.value
    #expect(store.savedProjectTransitions[project.id] == nil)
    #expect(store.savedProcessTransitions.isEmpty)

    let stopProjTask = Task { await store.stopProject(id: project.id) }
    for _ in 0..<50 where store.savedProjectTransitions[project.id] == nil {
        await Task.yield()
    }
    #expect(store.savedProjectTransitions[project.id] == .stopping)
    await stopProjTask.value
    #expect(store.savedProjectTransitions[project.id] == nil)
    #expect(store.savedProcessTransitions.isEmpty)

    // 4. RuntimeDisplayState resolution precedence
    let dummyState = SavedProjectProcessRuntimeState(process: web)
    #expect(RuntimeDisplayState.resolve(transition: .stopping, supervisedState: .running, isRunning: false) == .stopping)
    #expect(RuntimeDisplayState.resolve(transition: nil, supervisedState: .stopping, isRunning: false) == .stopping)
    #expect(RuntimeDisplayState.resolve(transition: nil, supervisedState: .starting, isRunning: false) == .starting)
    #expect(store.displayState(forSavedProcess: dummyState) == .stopped)
}

@MainActor
@Test func runtimeStoreReattachesShellScriptAndExecSavedProcessesAcrossReloadAndRejectsPIDReuse() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-sh-reattach-\(UUID().uuidString)", isDirectory: true)
    let appDir = tempBase.appendingPathComponent("my-app", isDirectory: true)
    let minioSubdir = appDir.appendingPathComponent("local-minio", isDirectory: true)
    let unrelatedDir = tempBase.appendingPathComponent("unrelated", isDirectory: true)
    try FileManager.default.createDirectory(at: minioSubdir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: unrelatedDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    func allocateFreePort() throws -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: "Test", code: 1) }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else { throw NSError(domain: "Test", code: 2) }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        guard nameRes == 0 else { throw NSError(domain: "Test", code: 3) }
        return UInt16(bigEndian: addr.sin_port)
    }

    let restPort = try allocateFreePort()
    let minioPort = try allocateFreePort()

    // 1. ./run-local.sh <subcommand> spawns child python listener without exec (script shell remains parent)
    let runLocalScript = appDir.appendingPathComponent("run-local.sh")
    let runLocalBody = """
    #!/bin/bash
    SUBCMD="$1"
    if [ "$SUBCMD" = "rest-api" ]; then
      /usr/bin/python3 -u -c "import socket, time; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(('127.0.0.1', \(restPort))); s.listen(5); time.sleep(120)"
    fi
    """
    try runLocalBody.write(to: runLocalScript, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runLocalScript.path)

    // 2. ./local-minio/start-minio.sh cds into subdirectory and uses exec (shell command line disappears)
    let minioScript = minioSubdir.appendingPathComponent("start-minio.sh")
    let minioBody = """
    #!/bin/sh
    cd "\(minioSubdir.path)" || exit 1
    exec /usr/bin/python3 -u -c "import socket, time; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(('127.0.0.1', \(minioPort))); s.listen(5); time.sleep(120)"
    """
    try minioBody.write(to: minioScript, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: minioScript.path)

    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let probe1 = PortProbe()
    let supervisor1 = ProcessSupervisor(portProbe: probe1, shellPathOverride: "/bin/zsh", shellFlag: "-lc")
    let store1 = RuntimeStore(
        preferencesStore: prefsStore,
        portProbe: probe1,
        supervisor: supervisor1,
        composeService: DockerComposeService(runner: StubOfflineDockerRunner())
    )

    let restProc = SavedProjectProcess(
        name: "rest-api",
        command: "./run-local.sh rest-api",
        workingDirectory: appDir.path,
        port: nil
    )
    let minioProc = SavedProjectProcess(
        name: "minio",
        command: "./local-minio/start-minio.sh",
        workingDirectory: appDir.path,
        port: nil
    )
    let project = store1.createSavedProject(name: "My App", processes: [restProc, minioProc])

    await store1.startProject(id: project.id)
    for _ in 0..<50 {
        await store1.refreshNow()
        if store1.matchingLivePort(for: restProc) != nil && store1.matchingLivePort(for: minioProc) != nil {
            break
        }
        try await Task.sleep(nanoseconds: 50_000_000)
    }

    let initialRestPort = try #require(store1.matchingLivePort(for: restProc))
    let initialMinioPort = try #require(store1.matchingLivePort(for: minioProc))
    #expect(initialRestPort.port == restPort)
    #expect(initialMinioPort.port == minioPort)
    #expect(prefsStore.load().savedProcessAttachmentHints[restProc.id.uuidString] != nil)
    #expect(prefsStore.load().savedProcessAttachmentHints[minioProc.id.uuidString] != nil)

    // 3. Simulate DevBar quit + reopen (fresh RuntimeStore + empty in-memory ProcessSupervisor)
    // Test Popover-only mode (Console closed) first
    let probe2 = PortProbe()
    let supervisor2 = ProcessSupervisor(portProbe: probe2, shellPathOverride: "/bin/zsh", shellFlag: "-lc")
    let reloadedStore = RuntimeStore(
        preferencesStore: prefsStore,
        portProbe: probe2,
        supervisor: supervisor2,
        composeService: DockerComposeService(runner: StubOfflineDockerRunner())
    )
    await reloadedStore.refreshNow()

    let reloadedProjection = try #require(reloadedStore.popoverProjection.savedProjects.first { $0.id == project.id })
    #expect(reloadedProjection.runningCount == 2)
    #expect(reloadedProjection.processes.allSatisfy { $0.isRunning })
    #expect(reloadedStore.matchingLivePort(for: restProc)?.port == restPort)
    #expect(reloadedStore.matchingLivePort(for: minioProc)?.port == minioPort)
    // Omitted from unowned Active Ports in Popover across all tabs
    for tab in RuntimeTab.allCases {
        reloadedStore.selectedPopoverTab = tab
        #expect(!reloadedStore.popoverProjection.historyItems.contains { $0.port == restPort || $0.port == minioPort })
    }
    reloadedStore.selectedPopoverTab = .dev

    // Also verify Console Window open mode omits owned processes from Workspaces/Other and routes to .dev
    reloadedStore.setConsoleWindowOpen(true)
    await reloadedStore.refreshNow()
    for tab in RuntimeTab.allCases {
        reloadedStore.consoleTab = tab
        let layout = reloadedStore.consoleRuntimeLayout
        let unownedProcs = (layout.projects + layout.other).flatMap(\.processes)
        #expect(!unownedProcs.contains { $0.listeningPorts.contains(restPort) || $0.listeningPorts.contains(minioPort) })
    }
    reloadedStore.openConsole(forSavedProcess: restProc)
    #expect(reloadedStore.consoleTab == .dev)

    // 4. Restart re-attached ./run-local.sh rest-api -> kills old tree and starts a new PID
    let oldRestLeafPID = try #require(reloadedStore.matchingLivePort(for: restProc)?.pid)
    let oldRestRootPID = reloadedStore.matchingLivePort(for: restProc)?.rootPID
    await reloadedStore.restartSavedProcess(restProc)
    for _ in 0..<50 {
        await reloadedStore.refreshNow()
        if let port = reloadedStore.matchingLivePort(for: restProc), port.pid != oldRestLeafPID {
            break
        }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    let restartedRest = try #require(reloadedStore.matchingLivePort(for: restProc))
    #expect(restartedRest.pid != oldRestLeafPID)
    if let oldRoot = oldRestRootPID, oldRoot > 1 {
        #expect(probe2.inspectProcess(pid: oldRoot) == nil)
    }

    // 5. Stop full project -> terminates script shell roots and descendants and releases both ports
    await reloadedStore.stopProject(id: project.id)
    for _ in 0..<40 {
        await reloadedStore.refreshNow()
        if !reloadedStore.hostPorts.contains(where: { $0.port == restPort || $0.port == minioPort }) {
            break
        }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    #expect(!reloadedStore.hostPorts.contains(where: { $0.port == restPort || $0.port == minioPort }))
    #expect(prefsStore.load().savedProcessAttachmentHints.isEmpty)

    // 6. PID-reuse rejection: a persisted hint pointing at a PID with mismatched startTimeMicros / cwd is ignored and cleared
    struct ReusedPIDProbe: PortProbing {
        let info: RawProcessInfo
        func scanListeners() -> [RawPortSample] { [] }
        func inspectProcess(pid: Int32) -> RawProcessInfo? {
            pid == info.pid ? info : nil
        }
    }
    let reusedPID: Int32 = 42424
    let staleHint = SavedProcessAttachmentHint(
        pid: reusedPID,
        rootPID: reusedPID,
        pgid: reusedPID,
        processStartTimeMicros: 1_700_000_000_000_000,
        workingDirectory: appDir.path,
        command: minioProc.command
    )
    var reusedPrefs = prefsStore.load()
    reusedPrefs.savedProcessAttachmentHints[minioProc.id.uuidString] = staleHint
    try prefsStore.save(reusedPrefs)

    let unrelatedInfo = RawProcessInfo(
        pid: reusedPID,
        ppid: 1,
        pgid: reusedPID,
        uid: getuid(),
        name: "Spotify",
        executablePath: "/Applications/Spotify.app/Contents/MacOS/Spotify",
        workingDirectory: unrelatedDir.path,
        commandLine: "/Applications/Spotify.app/Contents/MacOS/Spotify",
        startTimeMicros: 1_700_000_500_000_000
    )
    let reuseStore = RuntimeStore(
        preferencesStore: prefsStore,
        portProbe: ReusedPIDProbe(info: unrelatedInfo),
        composeService: DockerComposeService(runner: StubOfflineDockerRunner())
    )
    await reuseStore.refreshNow()

    #expect(reuseStore.matchingLiveProcess(for: minioProc) == nil)
    let projAfterReuseCheck = try #require(reuseStore.popoverProjection.savedProjects.first { $0.id == project.id })
    #expect(projAfterReuseCheck.runningCount == 0)
    #expect(prefsStore.load().savedProcessAttachmentHints[minioProc.id.uuidString] == nil)
}

@MainActor
@Test func runtimeStoreConsoleRuntimeLayoutWithSevenSupervisedSavedProcessesAnd500PlusProcesses() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-saved-layout-scale-\(UUID().uuidString)", isDirectory: true)
    let appDir = tempBase.appendingPathComponent("acads", isDirectory: true)
    let externalDir = tempBase.appendingPathComponent("external-web", isDirectory: true)
    try FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let probe = SavedProjectsTestPortProbe()
    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let supervisor = ProcessSupervisor(portProbe: probe, shellPathOverride: "/bin/sh", shellFlag: "-c")
    let store = RuntimeStore(
        preferencesStore: prefsStore,
        portProbe: probe,
        supervisor: supervisor,
        composeService: DockerComposeService(runner: StubOfflineDockerRunner())
    )

    let serviceNames = ["gateway", "auth", "courses", "billing", "search", "worker", "web"]
    let runnableProcesses = serviceNames.map { name in
        SavedProjectProcess(
            name: name,
            command: "echo \(name) >/dev/null; sleep 30",
            workingDirectory: appDir.path,
            port: nil
        )
    }
    let project = store.createSavedProject(name: "acads", processes: runnableProcesses)
    await store.startProject(id: project.id)
    defer {
        Task { await supervisor.stopAll() }
    }

    let supervised = await supervisor.allSupervisedProcesses()
    #expect(supervised.count == 7)

    var allSamples: [RawProcessSample] = []
    var listenerSamples: [RawPortSample] = []

    for (index, sup) in supervised.enumerated() {
        let supPID = try #require(sup.pid)
        let supPGID = sup.pgid ?? supPID
        allSamples.append(
            RawProcessSample(
                process: RawProcessInfo(
                    pid: supPID,
                    ppid: 1,
                    pgid: supPGID,
                    uid: getuid(),
                    name: "sh",
                    executablePath: "/bin/sh",
                    workingDirectory: appDir.path,
                    commandLine: sup.command
                ),
                cpuPercent: 0.1
            )
        )
        // Child node process listening on a port under each supervised shell root.
        let childPID = Int32(50_000 + index)
        let childInfo = RawProcessInfo(
            pid: childPID,
            ppid: supPID,
            pgid: supPGID,
            uid: getuid(),
            name: "node",
            executablePath: "/usr/local/bin/node",
            workingDirectory: appDir.path,
            commandLine: "node server-\(index).js"
        )
        allSamples.append(RawProcessSample(process: childInfo, cpuPercent: 1.5))
        listenerSamples.append(
            RawPortSample(
                port: UInt16(4100 + index),
                process: childInfo,
                cpuPercent: 1.5
            )
        )
    }

    // Add 1 external listening dev process in externalDir that SHOULD appear in consoleRuntimeLayout.projects
    let externalInfo = RawProcessInfo(
        pid: 60_001,
        ppid: 1,
        pgid: 60_001,
        uid: getuid(),
        name: "node",
        executablePath: "/usr/local/bin/node",
        workingDirectory: externalDir.path,
        commandLine: "pnpm dev"
    )
    allSamples.append(RawProcessSample(process: externalInfo, cpuPercent: 2.0))
    listenerSamples.append(RawPortSample(port: 5173, process: externalInfo, cpuPercent: 2.0))

    // Add 520 unrelated background system processes.
    for i in 0..<520 {
        let pid = Int32(70_000 + i)
        let ppid: Int32 = i % 5 == 0 ? 1 : Int32(70_000 + (i - 1))
        allSamples.append(
            RawProcessSample(
                process: RawProcessInfo(
                    pid: pid,
                    ppid: ppid,
                    pgid: pid,
                    uid: getuid(),
                    name: "worker-\(i)",
                    executablePath: "/usr/bin/worker",
                    workingDirectory: "/tmp",
                    commandLine: "worker --id \(i)"
                ),
                cpuPercent: 0.0
            )
        )
    }

    probe.allProcessSamples = allSamples
    probe.listenerSamples = listenerSamples

    store.setConsoleWindowOpen(true)
    await store.refreshNow()

    let clock = ContinuousClock()
    var layout: (projects: [RuntimeGroup], other: [RuntimeGroup]) = ([], [])
    let elapsed = clock.measure {
        layout = store.consoleRuntimeLayout
    }

    // All 7 saved project processes and their listening children are excluded from runtime layout,
    // leaving only the single external project group.
    #expect(layout.projects.count == 1)
    #expect(layout.projects.first?.title == "external-web")
    #expect(layout.projects.first?.processes.map(\.pid) == [60_001])
    #expect(layout.other.isEmpty)
    #expect(elapsed < .milliseconds(150))

    await store.stopProject(id: project.id)
}

@MainActor
@Test func runtimeStoreLogOnlySupervisorUpdatesDoNotInvalidateSidebarOrConsoleSavedProjects() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-sidebar-isolation-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempBase, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let probe = SavedProjectsTestPortProbe()
    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let supervisor = ProcessSupervisor(portProbe: probe, shellPathOverride: "/bin/sh", shellFlag: "-c")
    let store = RuntimeStore(
        preferencesStore: prefsStore,
        portProbe: probe,
        supervisor: supervisor,
        composeService: DockerComposeService(runner: StubOfflineDockerRunner())
    )

    let cmd = "sleep 0.15; echo tick1; sleep 0.15; echo tick2; sleep 0.15; echo tick3; sleep 30"
    let proc = SavedProjectProcess(name: "worker", command: cmd, workingDirectory: tempBase.path, port: nil)
    let project = store.createSavedProject(name: "IsolationProj", processes: [proc])

    await store.startSavedProcess(proc)
    let sup = try #require(store.supervisedProcesses.first)
    let supPID = try #require(sup.pid)
    let hostProc = SystemProcess(pid: supPID, ppid: 1, pgid: sup.pgid ?? supPID, uid: getuid(), name: "sh", commandLine: cmd)

    let observationFired = OSAllocatedUnfairLock(initialState: false)
    withObservationTracking {
        _ = store.consoleSavedProjects
        _ = store.displayState(forHostProcess: hostProc)
    } onChange: {
        observationFired.withLock { $0 = true }
    }

    let initialVersion = store.consoleSidebarVersion
    let initialComputeCount = store.consoleSavedProjectsComputeCount
    #expect(initialComputeCount >= 1)

    // Repeated reads hit memoized consoleSavedProjects cache.
    let cachedProjects = store.consoleSavedProjects
    #expect(cachedProjects.first?.project.id == project.id)
    #expect(cachedProjects.first?.processes.first?.isRunning == true)
    #expect(store.consoleSavedProjectsComputeCount == initialComputeCount)

    // Wait for supervisor's 100ms output publication to append new lines without lifecycle changes.
    let initialLineCount = store.supervisedProcesses.first?.logLines.count ?? 0
    for _ in 0..<40 {
        if (store.supervisedProcesses.first?.logLines.count ?? 0) > initialLineCount + 1 {
            break
        }
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect((store.supervisedProcesses.first?.logLines.count ?? 0) > initialLineCount)
    #expect(store.consoleSidebarVersion == initialVersion)
    #expect(!observationFired.withLock { $0 })

    // Reading consoleSavedProjects after log ticks still hits cache without recomputing.
    _ = store.consoleSavedProjects
    #expect(store.consoleSavedProjectsComputeCount == initialComputeCount)

    // Lifecycle change (stopping the process) MUST bump sidebar version, fire observation, and recompute.
    await store.stopSavedProcess(proc)
    #expect(store.consoleSidebarVersion > initialVersion)
    #expect(observationFired.withLock { $0 })

    let afterStop = store.consoleSavedProjects
    #expect(store.consoleSavedProjectsComputeCount == initialComputeCount + 1)
    #expect(afterStop.first?.processes.first?.isRunning == false)
}

@Test func savedProjectDisplayLabelDisambiguatesDuplicateNamesWithFolder() {
    let admin = SavedProjectProcess(
        name: "admin",
        command: "npm run start",
        workingDirectory: "/workspace/mentor/admin",
        port: 3000
    )
    let merchant = SavedProjectProcess(
        name: "npm run start",
        command: "npm run start",
        workingDirectory: "/workspace/mentor/merchant-dashboard",
        port: 8000
    )
    let server = SavedProjectProcess(
        name: "npm run start",
        command: "npm run start",
        workingDirectory: "/workspace/mentor/server",
        port: 4000
    )
    let project = SavedProject(name: "Mentor DMG", processes: [admin, merchant, server])

    #expect(project.displayLabel(for: admin) == "admin")
    #expect(project.displayLabel(for: merchant) == "merchant-dashboard · npm run start")
    #expect(project.displayLabel(for: server) == "server · npm run start")

    // When duplicate processes also share the leaf folder name, include parent/folder.
    let appA = SavedProjectProcess(name: "npm run dev", command: "npm run dev", workingDirectory: "/workspace/app-a/web")
    let appB = SavedProjectProcess(name: "npm run dev", command: "npm run dev", workingDirectory: "/workspace/app-b/web")
    let nestedProject = SavedProject(name: "Monorepo", processes: [appA, appB])

    #expect(nestedProject.displayLabel(for: appA) == "app-a/web · npm run dev")
    #expect(nestedProject.displayLabel(for: appB) == "app-b/web · npm run dev")
}

@MainActor
@Test func runtimeStoreExportSavedProjectRespectsIncludeExportAttributionPreference() throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-saved-attr-\(UUID().uuidString)", isDirectory: true)
    let apiDir = tempBase.appendingPathComponent("api", isDirectory: true)
    try FileManager.default.createDirectory(at: apiDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let store = RuntimeStore(preferencesStore: prefsStore)
    let created = store.createSavedProject(
        name: "Demo",
        processes: [
            SavedProjectProcess(name: "api", command: "node api-server.mjs", workingDirectory: apiDir.path, port: 8080)
        ]
    )

    // Default (enabled)
    let defaultURL = tempBase.appendingPathComponent("default-mprocs.yaml")
    try store.exportSavedProject(id: created.id, toMprocsURL: defaultURL)
    let defaultYAML = try String(contentsOf: defaultURL, encoding: .utf8)
    #expect(defaultYAML.hasPrefix("# Generated with Devsport (https://devsport.app) — open in Devsport for 1-click Start All\nprocs:\n"))
    let importedDefault = try store.importSavedProject(fromMprocsURL: defaultURL, projectName: "Reimported Default")
    #expect(importedDefault.processes.first?.command == "node api-server.mjs")

    // Opt-out (disabled)
    store.updatePreferences { $0.includeExportAttribution = false }
    let optOutURL = tempBase.appendingPathComponent("optout-mprocs.yaml")
    try store.exportSavedProject(id: created.id, toMprocsURL: optOutURL)
    let optOutYAML = try String(contentsOf: optOutURL, encoding: .utf8)
    #expect(optOutYAML.hasPrefix("procs:\n"))
    #expect(!optOutYAML.contains("Generated with Devsport"))
    let importedOptOut = try store.importSavedProject(fromMprocsURL: optOutURL, projectName: "Reimported OptOut")
    #expect(importedOptOut.processes.first?.command == "node api-server.mjs")
}

@Test func savedProjectProcessDecodesStartByDefaultTrueWhenAbsent() throws {
    let legacyJSON = """
    {
      "id": "11111111-1111-1111-1111-111111111111",
      "name": "web",
      "command": "npm run dev",
      "workingDirectory": "/tmp/web",
      "port": 3000
    }
    """
    let decoded = try JSONDecoder().decode(SavedProjectProcess.self, from: Data(legacyJSON.utf8))
    #expect(decoded.startByDefault == true)

    let disabledJSON = """
    {
      "id": "22222222-2222-2222-2222-222222222222",
      "name": "worker",
      "command": "npm run worker",
      "workingDirectory": "/tmp/worker",
      "startByDefault": false
    }
    """
    let decodedDisabled = try JSONDecoder().decode(SavedProjectProcess.self, from: Data(disabledJSON.utf8))
    #expect(decodedDisabled.startByDefault == false)
}

@MainActor
@Test func runtimeStoreStartProjectSkipsDisabledStartByDefaultAndIndividualStartStillLaunches() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-start-by-default-\(UUID().uuidString)", isDirectory: true)
    let webDir = tempBase.appendingPathComponent("web", isDirectory: true)
    let workerDir = tempBase.appendingPathComponent("worker", isDirectory: true)
    try FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: workerDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let probe = PortProbe()
    let supervisor = ProcessSupervisor(portProbe: probe, shellPathOverride: "/bin/zsh", shellFlag: "-lc")
    let store = RuntimeStore(preferencesStore: prefsStore, portProbe: probe, supervisor: supervisor)

    let webProc = SavedProjectProcess(
        name: "web",
        command: "/bin/sleep 20",
        workingDirectory: webDir.path,
        startByDefault: true
    )
    let workerProc = SavedProjectProcess(
        name: "worker",
        command: "/bin/sleep 25",
        workingDirectory: workerDir.path,
        startByDefault: false
    )
    let project = store.createSavedProject(name: "Selective", processes: [webProc, workerProc])

    await store.startProject(id: project.id)
    #expect(store.matchingSupervisedProcess(for: webProc)?.state == .running)
    #expect(store.matchingSupervisedProcess(for: workerProc) == nil)

    // Individual start still launches manual-only process
    await store.startSavedProcess(workerProc)
    #expect(store.matchingSupervisedProcess(for: workerProc)?.state == .running)

    await supervisor.stopAll(gracePeriod: 0.2)
}

@MainActor
@Test func runtimeStoreRunningSupervisedProcessesAndStopAndTerminateStopsActiveProcesses() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-quit-stop-\(UUID().uuidString)", isDirectory: true)
    let webDir = tempBase.appendingPathComponent("web", isDirectory: true)
    try FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let probe = PortProbe()
    let supervisor = ProcessSupervisor(portProbe: probe, shellPathOverride: "/bin/zsh", shellFlag: "-lc")
    let store = RuntimeStore(preferencesStore: prefsStore, portProbe: probe, supervisor: supervisor)

    #expect(store.runningSupervisedProcesses().isEmpty)

    let proc = SavedProjectProcess(
        name: "web",
        command: "/bin/sleep 20",
        workingDirectory: webDir.path,
        startByDefault: true
    )
    _ = store.createSavedProject(name: "QuitTest", processes: [proc])
    await store.startSavedProcess(proc)

    let active = store.runningSupervisedProcesses()
    #expect(active.count == 1)
    #expect(active.first?.command == "/bin/sleep 20")

    await store.stopAndTerminateSupervisedProcesses()
    #expect(store.runningSupervisedProcesses().isEmpty)
    #expect(store.isRunning == false)
}

@MainActor
@Test func runtimeStoreSavedProjectsAppearOnlyInDevAndAreOmittedFromAIAgentsTab() {
    let store = RuntimeStore(
        preferencesStore: PreferencesStore(
            jsonFileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("devbar-saved-ai-omission-\(UUID().uuidString).json")
        )
    )
    let proc = SavedProjectProcess(
        name: "api",
        command: "npm run dev",
        workingDirectory: "/Users/dev/claude-clone",
        port: 3000
    )
    _ = store.createSavedProject(name: "Claude Clone", processes: [proc])

    store.selectedPopoverTab = .dev
    #expect(store.popoverProjection.savedProjects.count == 1)
    store.consoleTab = .dev
    #expect(store.consoleSavedProjects.count == 1)

    for tab in RuntimeTab.allCases where tab != .dev {
        store.selectedPopoverTab = tab
        #expect(store.popoverProjection.savedProjects.isEmpty)
        store.consoleTab = tab
        #expect(store.consoleSavedProjects.isEmpty)
    }

    store.selectedPopoverTab = .aiAgents
    #expect(store.popoverProjection.savedProjects.isEmpty)
    store.consoleTab = .aiAgents
    #expect(store.consoleSavedProjects.isEmpty)
}
