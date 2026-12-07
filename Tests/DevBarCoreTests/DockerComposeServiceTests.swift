import Foundation
import Testing
@testable import DevBarCore

private final class MockDockerCLIRunner: DockerCLIRunning, @unchecked Sendable {
    struct RecordedCall: Equatable {
        let executable: String
        let arguments: [String]
        let currentDirectory: String?
    }

    private let lock = NSLock()
    var executablePath: String? = "/opt/homebrew/bin/docker"
    var psResult: DockerCommandResult = DockerCommandResult(exitCode: 1, stderr: "Cannot connect to the Docker daemon")
    var actionResult: DockerCommandResult = DockerCommandResult(exitCode: 0)
    var recordedCalls: [RecordedCall] = []
    private var eventContinuation: AsyncThrowingStream<String, Error>.Continuation?

    func resolveDockerExecutable() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return executablePath
    }

    func runCommand(
        executable: String,
        arguments: [String],
        currentDirectory: String?
    ) async throws -> DockerCommandResult {
        lock.withLock {
            recordedCalls.append(RecordedCall(executable: executable, arguments: arguments, currentDirectory: currentDirectory))
            let isPS = (arguments.first == "ps")
            return isPS ? psResult : actionResult
        }
    }

    func streamEvents(
        executable: String,
        arguments: [String]
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            self.lock.lock()
            self.eventContinuation = continuation
            self.lock.unlock()
        }
    }

    func emitEvent(_ jsonLine: String) {
        lock.lock()
        let cont = eventContinuation
        lock.unlock()
        cont?.yield(jsonLine)
    }

    func finishEventStream(error: Error? = nil) {
        lock.lock()
        let cont = eventContinuation
        eventContinuation = nil
        lock.unlock()
        if let error {
            cont?.finish(throwing: error)
        } else {
            cont?.finish()
        }
    }
}

private actor UpdateCollector {
    var updates: [ComposeRuntimeUpdate] = []
    func append(_ update: ComposeRuntimeUpdate) {
        updates.append(update)
    }
    func latest() -> ComposeRuntimeUpdate? {
        updates.last
    }
}

@Test func dockerComposeServiceHandlesOfflineRecoveryEventsAndStartStopRestartCommands() async throws {
    let wt = WorktreeEntry(
        path: "/Users/dev/my-saas",
        branch: "main",
        isMainWorktree: true,
        composeManifestPaths: ["/Users/dev/my-saas/compose.yaml"]
    )
    let repo = WorkspaceRepo(rootPath: "/Users/dev/my-saas", worktrees: [wt])

    let mockRunner = MockDockerCLIRunner()
    let collector = UpdateCollector()

    let service = DockerComposeService(
        runner: mockRunner,
        offlineRetryInterval: 0.08,
        eventDebounceInterval: 0.03,
        repositoriesProvider: { [repo] }
    )
    await service.setOnUpdate { update in
        Task { await collector.append(update) }
    }

    // 1. Daemon starts offline -> graceful offline state without throwing
    await service.startMonitoring()
    for _ in 0..<20 {
        if let latest = await collector.latest(), !latest.isDaemonOnline {
            break
        }
        try await Task.sleep(nanoseconds: 20_000_000)
    }
    let initialOffline = try #require(await collector.latest())
    #expect(!initialOffline.isDaemonOnline)
    #expect(initialOffline.stacks.isEmpty)

    // 2. Daemon comes online with 0 containers, then an external `docker compose up -d` fires a start event
    mockRunner.psResult = DockerCommandResult(exitCode: 0, stdout: "")
    for _ in 0..<30 {
        if let latest = await collector.latest(), latest.isDaemonOnline {
            break
        }
        try await Task.sleep(nanoseconds: 25_000_000)
    }
    #expect(try #require(await collector.latest()).isDaemonOnline)

    mockRunner.psResult = DockerCommandResult(
        exitCode: 0,
        stdout: """
        {"ID":"aa11bb22","Image":"postgres:16","Labels":"com.docker.compose.project=my-saas,com.docker.compose.project.config_files=/Users/dev/my-saas/compose.yaml,com.docker.compose.project.working_dir=/Users/dev/my-saas,com.docker.compose.service=postgres","Names":"my-saas-postgres-1","Ports":"0.0.0.0:5432->5432/tcp","State":"running","Status":"Up 1 second"}
        """
    )
    mockRunner.emitEvent(#"{"Action":"start","Type":"container","id":"aa11bb22"}"#)

    var sawRunningStack = false
    for _ in 0..<30 {
        if let latest = await collector.latest(),
           latest.stacks.first?.status == .running,
           latest.ports.contains(where: { $0.port == 5432 }) {
            sawRunningStack = true
            break
        }
        try await Task.sleep(nanoseconds: 25_000_000)
    }
    #expect(sawRunningStack)

    // 3. Verify stack-level Start (`up -d`), Stop (`stop`), and Restart (`restart`) command construction
    let stack = ComposeStack(
        projectName: "my-saas",
        workingDirectory: "/Users/dev/my-saas",
        manifestPath: "/Users/dev/my-saas/compose.yaml",
        workspaceID: wt.id,
        repoID: repo.id,
        status: .stopped
    )

    try await service.performAction(.start, on: stack)
    try await service.performAction(.stop, on: stack)
    try await service.performAction(.restart, on: stack)

    let composeCalls = mockRunner.recordedCalls.filter { $0.arguments.first == "compose" }
    #expect(composeCalls.count == 3)
    #expect(composeCalls[0].arguments == ["compose", "-f", "/Users/dev/my-saas/compose.yaml", "up", "-d"])
    #expect(composeCalls[0].currentDirectory == "/Users/dev/my-saas")
    #expect(composeCalls[1].arguments == ["compose", "-f", "/Users/dev/my-saas/compose.yaml", "-p", "my-saas", "stop"])
    #expect(composeCalls[2].arguments == ["compose", "-f", "/Users/dev/my-saas/compose.yaml", "-p", "my-saas", "restart"])

    await service.stopMonitoring()
}
