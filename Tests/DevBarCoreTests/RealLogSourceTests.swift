import Foundation
import os
import Testing
@testable import DevBarCore

@Test(.enabled(if: ProcessInfo.processInfo.environment["DEVBAR_CHECK_UNIFIED"] == "1"))
func syntheticUnifiedSource() async throws {
    let stream = SystemUnifiedLogStreamer()
    let token = UUID().uuidString
    let seen = OSAllocatedUnfairLock(initialState: false)
    let task = Task {
        await stream.consumeLive(pid: getpid()) { batch in
            for case let .entry(entry) in batch where entry.message.contains(token) {
                seen.withLock { $0 = true }
            }
        }
    }
    defer { task.cancel() }
    let logger = Logger(subsystem: "devbar.tests", category: "synthetic")
    for _ in 0..<20 {
        try await Task.sleep(for: .milliseconds(250))
        logger.notice("DevBar fixture \(token, privacy: .public)")
        if seen.withLock({ $0 }) { break }
    }
    #expect(seen.withLock { $0 })
    task.cancel()
    await task.value
    let history = await stream.fetchRecentEntries(pid: getpid(), lastWindow: "1m")
    #expect(history.entries.contains { $0.message.contains(token) })
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DEVBAR_CHECK_DOCKER_ID"] != nil))
func syntheticDockerSource() async throws {
    let runner = SystemDockerCLIRunner()
    let id = try #require(ProcessInfo.processInfo.environment["DEVBAR_CHECK_DOCKER_ID"])
    let executable = try #require(runner.resolveDockerExecutable())
    let output = OSAllocatedUnfairLock(initialState: [String]())
    try await runner.consumeLogs(executable: executable, arguments: ["logs", "--tail", "400", "-f", id]) { batch in
        output.withLock { $0 += batch }
    }
    #expect(output.withLock { $0 } == ["devbar-one", "devbar-two"])
}
