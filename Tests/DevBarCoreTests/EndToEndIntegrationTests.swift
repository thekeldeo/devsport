import Foundation
import Testing
@testable import DevBarCore

@MainActor
@Test func endToEndLiveWorkspacePortGroupingSupervisedRestartLogsAndComposeFallback() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-e2e-\(UUID().uuidString)", isDirectory: true)
    let codeRoot = tempBase.appendingPathComponent("workspaces", isDirectory: true)
    let repoDir = codeRoot.appendingPathComponent("saas-platform", isDirectory: true)
    try FileManager.default.createDirectory(at: repoDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    // 1. Initialize Git repository on branch feat/m1-e2e with a dormant compose.yaml
    var env = ProcessInfo.processInfo.environment
    env["GIT_AUTHOR_NAME"] = "Dev"
    env["GIT_AUTHOR_EMAIL"] = "dev@example.com"
    env["GIT_COMMITTER_NAME"] = "Dev"
    env["GIT_COMMITTER_EMAIL"] = "dev@example.com"

    func git(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = args
        p.currentDirectoryURL = repoDir
        p.environment = env
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        try p.run()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
    }

    try git(["init", "-b", "feat/m1-e2e"])
    try "services:\n  redis:\n    image: redis:7\n"
        .write(to: repoDir.appendingPathComponent("compose.yaml"), atomically: true, encoding: .utf8)
    try git(["add", "."])
    try git(["commit", "-m", "e2e setup"])

    // 2. Spawn an initial external TCP server inside repoDir
    let extServer = Process()
    extServer.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    extServer.arguments = [
        "-u", "-c",
        """
        import socket, time
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        s.bind(('127.0.0.1', 0))
        s.listen(5)
        print(s.getsockname()[1], flush=True)
        time.sleep(30)
        """
    ]
    extServer.currentDirectoryURL = repoDir
    let outPipe = Pipe()
    extServer.standardOutput = outPipe
    extServer.standardError = Pipe()
    try extServer.run()
    defer {
        if extServer.isRunning {
            extServer.terminate()
            extServer.waitUntilExit()
        }
    }

    var portText = ""
    while !portText.contains("\n") {
        let data = outPipe.fileHandleForReading.availableData
        if data.isEmpty { break }
        portText += String(data: data, encoding: .utf8) ?? ""
    }
    let testPort = try #require(UInt16(portText.trimmingCharacters(in: .whitespacesAndNewlines)))

    // 3. Configure RuntimeStore watching codeRoot and custom restart override for deterministic log output
    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    var initialPrefs = AppPreferences(watchedWorkspaceRoots: [codeRoot.path])
    initialPrefs.setRestartCommand(
        """
        /usr/bin/python3 -u -c "import socket, time; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(('127.0.0.1', \(testPort))); s.listen(5); print('E2E_RESTARTED_READY_ON_\(testPort)', flush=True); time.sleep(30)"
        """,
        forWorkspace: repoDir.path
    )
    try prefsStore.save(initialPrefs)

    let probe = PortProbe()
    let supervisor = ProcessSupervisor(portProbe: probe, shellPathOverride: "/bin/zsh", shellFlag: "-lc")
    let store = RuntimeStore(
        preferencesStore: prefsStore,
        portProbe: probe,
        supervisor: supervisor
    )

    await store.repoIndex.configureWatchedRoots([codeRoot.path])
    await store.supervisor.setOnChange { [weak store] procs in
        Task { @MainActor in
            _ = store
            _ = procs
        }
    }
    _ = await store.composeService.refreshSnapshot()
    await store.refreshNow()

    // 4. Verify live host port AND Compose manifest group together under saas-platform (feat/m1-e2e)
    let group = try #require(store.workspaceGroups.first { $0.repo.name == "saas-platform" })
    #expect(group.worktree.branch == "feat/m1-e2e")
    let groupedPort = try #require(group.ports.first { $0.port == testPort })
    #expect(groupedPort.tier == .workspaceOwned)
    #expect(group.composeStacks.count == 1)
    let composeStatus = group.composeStacks[0].status
    #expect(composeStatus == .stopped || composeStatus == .daemonOffline)

    // 5. Trigger supervised Restart on groupedPort and verify server comes back up with live buffered logs
    await store.restartPort(groupedPort)

    var relaunchedPort: ListeningPort?
    var capturedLogs: [String] = []
    for _ in 0..<40 {
        await store.refreshNow()
        let procs = await supervisor.allSupervisedProcesses()
        if let matchProc = procs.first(where: { $0.port == testPort }) {
            capturedLogs = matchProc.logLines
        }
        if let found = store.hostPorts.first(where: { $0.port == testPort && $0.pid != extServer.processIdentifier }),
           capturedLogs.contains("E2E_RESTARTED_READY_ON_\(testPort)") {
            relaunchedPort = found
            break
        }
        try await Task.sleep(nanoseconds: 75_000_000)
    }

    let restarted = try #require(relaunchedPort)
    #expect(capturedLogs.contains("E2E_RESTARTED_READY_ON_\(testPort)"))

    // 6. Clean up restarted server via killPort
    await store.killPort(restarted)
    #expect(!store.hostPorts.contains { $0.port == testPort })
}
