import Foundation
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
