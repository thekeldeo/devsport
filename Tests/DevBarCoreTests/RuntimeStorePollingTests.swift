import Foundation
import Testing
@testable import DevBarCore

private struct StubPortProbe: PortProbing {
    let samples: [RawPortSample]

    func scanListeners() -> [RawPortSample] {
        samples
    }

    func inspectProcess(pid: Int32) -> RawProcessInfo? {
        samples.first { $0.process.pid == pid }?.process
    }
}

private struct InMemoryPreferencesStore: PreferencesPersisting {
    func load() -> AppPreferences { AppPreferences() }
    func save(_ preferences: AppPreferences) throws {}
}

private struct StubOfflineDockerRunner: DockerCLIRunning {
    func resolveDockerExecutable() -> String? { nil }

    func runCommand(
        executable: String,
        arguments: [String],
        currentDirectory: String?
    ) async throws -> DockerCommandResult {
        DockerCommandResult(exitCode: 1)
    }

    func streamEvents(
        executable: String,
        arguments: [String]
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

@MainActor
@Test func runtimeStoreSwitchesPollingCadenceBetween2sOpenAnd15sClosed() async throws {
    let stubProbe = StubPortProbe(samples: [
        RawPortSample(
            port: 6379,
            process: RawProcessInfo(
                pid: 2222,
                ppid: 1,
                pgid: 2222,
                uid: 501,
                name: "redis-server",
                executablePath: "/opt/homebrew/bin/redis-server",
                workingDirectory: "/tmp"
            ),
            cpuPercent: 0.4
        )
    ])

    // 1. Verify exact default 2s / 15s cadence constants and state transitions
    let defaultStore = RuntimeStore(
        preferencesStore: InMemoryPreferencesStore(),
        portProbe: stubProbe,
        composeService: DockerComposeService(runner: StubOfflineDockerRunner())
    )
    #expect(defaultStore.openPollInterval == 2.0)
    #expect(defaultStore.closedPollInterval == 15.0)
    #expect(!defaultStore.isPopoverOpen)
    #expect(defaultStore.currentPollInterval == 15.0)

    defaultStore.setPopoverOpen(true)
    #expect(defaultStore.isPopoverOpen)
    #expect(defaultStore.currentPollInterval == 2.0)

    defaultStore.setPopoverOpen(false)
    #expect(!defaultStore.isPopoverOpen)
    #expect(defaultStore.currentPollInterval == 15.0)

    // 2. Verify live timer loop accelerates when popover opens and slows when closed
    let fastStore = RuntimeStore(
        preferencesStore: InMemoryPreferencesStore(),
        portProbe: stubProbe,
        composeService: DockerComposeService(runner: StubOfflineDockerRunner()),
        openPollInterval: 0.06,
        closedPollInterval: 0.50
    )
    fastStore.start()
    for _ in 0..<30 {
        if fastStore.refreshCount >= 1 { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }
    let baselineWhenClosed = fastStore.refreshCount
    #expect(baselineWhenClosed >= 1)

    fastStore.setPopoverOpen(true)
    #expect(fastStore.currentPollInterval == 0.06)
    for _ in 0..<30 {
        if fastStore.refreshCount >= baselineWhenClosed + 2 { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }
    let countWhileOpen = fastStore.refreshCount
    #expect(countWhileOpen >= baselineWhenClosed + 2)

    fastStore.setPopoverOpen(false)
    #expect(fastStore.currentPollInterval == 0.50)
    fastStore.stop()
    #expect(!fastStore.isRunning)
    #expect(fastStore.unattachedDevPorts.map(\.port) == [6379])
}
