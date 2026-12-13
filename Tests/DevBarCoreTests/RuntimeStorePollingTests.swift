import Foundation
import os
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

struct StubOfflineDockerRunner: DockerCLIRunning {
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

@MainActor
@Test func runtimeStoreTracksIsRefreshingAndIsAttachingLogStreamLifecycle() async throws {
    final class GatedScanProbe: PortProbing, @unchecked Sendable {
        let started = OSAllocatedUnfairLock(initialState: false)
        let releaseScan = DispatchSemaphore(value: 0)

        func scanListeners() -> [RawPortSample] {
            started.withLock { $0 = true }
            _ = releaseScan.wait(timeout: .now() + 5)
            return []
        }

        func inspectProcess(pid: Int32) -> RawProcessInfo? { nil }
    }

    actor UnifiedGate {
        private var cont: CheckedContinuation<Void, Never>?
        private var open = false
        private(set) var started = false

        func wait() async {
            started = true
            if open { return }
            await withCheckedContinuation { cont = $0 }
        }

        func release() {
            open = true
            cont?.resume()
            cont = nil
        }
    }

    final class GatedUnified: UnifiedLogStreaming, @unchecked Sendable {
        let gate = UnifiedGate()
        func fetchRecentEntries(pid: Int32, lastWindow: String) async -> (entries: [UnifiedLogEntryPayload], statusNote: String?) {
            await gate.wait()
            return ([], nil)
        }
        func streamLiveEntries(pid: Int32) -> AsyncStream<UnifiedLogStreamEvent> {
            AsyncStream { $0.finish() }
        }
    }

    let probe = GatedScanProbe()
    let unified = GatedUnified()
    let logService = ProcessLogService(portProbe: probe, unifiedLogStreamer: unified, flushInterval: 0.005)
    let store = RuntimeStore(
        preferencesStore: InMemoryPreferencesStore(),
        portProbe: probe,
        composeService: DockerComposeService(runner: StubOfflineDockerRunner()),
        processLogService: logService
    )

    #expect(!store.isRefreshing)
    let refreshTask = Task { await store.refreshNow() }
    for _ in 0..<100 where !probe.started.withLock({ $0 }) {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(probe.started.withLock { $0 })
    #expect(store.isRefreshing)
    probe.releaseScan.signal()
    await refreshTask.value
    #expect(!store.isRefreshing)

    // Log stream attachment state
    #expect(!store.isAttachingLogStream)
    store.setConsoleWindowOpen(true)
    store.selectConsoleTarget(.hostProcess(pid: 999))
    #expect(store.isAttachingLogStream)

    for _ in 0..<100 where await !unified.gate.started {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(store.isAttachingLogStream)
    await unified.gate.release()

    for _ in 0..<100 where store.isAttachingLogStream {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(!store.isAttachingLogStream)
    store.setConsoleWindowOpen(false)
}
