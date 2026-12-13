import Foundation
import Testing
@testable import DevBarCore

private actor LineCollector {
    private(set) var lines: [String] = []
    private(set) var statuses: [String] = []

    func appendLines(_ newLines: [String]) {
        lines.append(contentsOf: newLines)
    }

    func appendStatus(_ status: String) {
        statuses.append(status)
    }
}

@Test func diskFileLogTailerReadsTrailingLinesAndTailsAppendsAndTruncation() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-file-tail-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logURL = tempDir.appendingPathComponent("service.log")
    let initialText = (1...10).map { "init-\($0)" }.joined(separator: "\n") + "\n"
    try initialText.write(to: logURL, atomically: true, encoding: .utf8)

    let tailer = DiskFileLogTailer(pollInterval: 0.04)
    let collector = LineCollector()

    let stream = tailer.tailFile(path: logURL.path, maxInitialBytes: 65_536, maxInitialLines: 4)
    let task = Task {
        for await event in stream {
            switch event {
            case let .lines(lines):
                await collector.appendLines(lines)
            case let .status(msg):
                await collector.appendStatus(msg)
            }
        }
    }
    defer { task.cancel() }

    // 1. Wait for trailing 4 initial lines
    for _ in 0..<40 {
        let current = await collector.lines
        if current.count >= 4 { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }
    #expect(await collector.lines == ["init-7", "init-8", "init-9", "init-10"])

    // 2. Append live lines to file
    let handle = try FileHandle(forWritingTo: logURL)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("live-1\nlive-2\n".utf8))
    try handle.close()

    for _ in 0..<40 {
        let current = await collector.lines
        if current.contains("live-2") { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }
    #expect(await collector.lines.suffix(2) == ["live-1", "live-2"])

    // 3. Truncate file and write new smaller content -> tailer resets offset safely
    try "after-truncate-1\n".write(to: logURL, atomically: false, encoding: .utf8)

    for _ in 0..<40 {
        let current = await collector.lines
        if current.contains("after-truncate-1") { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }
    #expect(await collector.lines.contains("after-truncate-1"))
}

@Test func diskFileLogTailerReportsMissingFileGracefully() async {
    let tailer = DiskFileLogTailer(pollInterval: 0.05)
    var events: [FileLogTailEvent] = []
    for await event in tailer.tailFile(path: "/nonexistent/devbar-missing-file.log") {
        events.append(event)
    }
    #expect(events.count == 1)
    if case let .status(msg) = events.first {
        #expect(msg.contains("Unable to read log file"))
    } else {
        Issue.record("Expected status event for missing file")
    }
}

private final class MockDockerLogRunner: DockerCLIRunning, @unchecked Sendable {
    private let lock = NSLock()
    var executable: String? = "/opt/homebrew/bin/docker"
    var capturedArgs: [String] = []
    var stubLines: [String] = []

    func resolveDockerExecutable() -> String? {
        lock.withLock { executable }
    }

    func runCommand(executable: String, arguments: [String], currentDirectory: String?) async throws -> DockerCommandResult {
        DockerCommandResult(exitCode: 0)
    }

    func streamEvents(executable: String, arguments: [String]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func streamLogs(executable: String, arguments: [String]) -> AsyncThrowingStream<String, Error> {
        lock.withLock {
            capturedArgs = arguments
        }
        let lines = lock.withLock { stubLines }
        return AsyncThrowingStream { continuation in
            for line in lines {
                continuation.yield(line)
            }
            continuation.finish()
        }
    }
}

@Test func systemDockerCLIRunnerAndServiceStreamStdoutAndStderrContainerLogs() async throws {
    // 1. Verify DockerComposeService passes expected `logs --tail 400 -f <id>` args
    let mockRunner = MockDockerLogRunner()
    mockRunner.stubLines = ["postgres ready", "accepting connections"]
    let service = DockerComposeService(runner: mockRunner)

    var received: [String] = []
    for try await line in await service.streamContainerLogs(containerID: "c-pg-1") {
        received.append(line)
    }
    #expect(mockRunner.capturedArgs == ["logs", "--tail", "400", "-f", "c-pg-1"])
    #expect(received == ["postgres ready", "accepting connections"])

    // 2. Verify SystemDockerCLIRunner.streamLogs merges stdout and stderr
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-docker-logs-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let script = tempDir.appendingPathComponent("mock-docker.sh")
    try """
    #!/bin/zsh
    echo "out-line-1"
    echo "err-line-1" >&2
    echo "out-line-2"
    """.write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

    let systemRunner = SystemDockerCLIRunner()
    var mergedLines: [String] = []
    for try await line in systemRunner.streamLogs(executable: script.path, arguments: ["logs", "--tail", "400", "-f", "abc"]) {
        mergedLines.append(line)
    }
    #expect(Set(mergedLines) == Set(["out-line-1", "err-line-1", "out-line-2"]))
}

@Test func logFramerHandlesEveryByteBoundaryAndSingleEOFFlush() {
    var decoder = LogFramer()
    let lines = "Γ🪵\r\n\n\u{1b}[31mred\u{1b}[0m\nlast".utf8.flatMap { decoder.consume([$0]) }
    #expect(lines.map(ANSISanitizer.strip) == ["Γ🪵", "", "red"])
    #expect(decoder.finish() == ["last"])
    #expect(decoder.finish().isEmpty)
}

@Test func floodAndQuietPipeBothProgressBeforeCancellation() async throws {
    let collector = LineCollector()
    let runner = SystemDockerCLIRunner()
    let task = Task {
        try await runner.consumeLogs(executable: "/bin/sh", arguments: ["-c", "echo quiet >&2; exec /usr/bin/yes flood"]) { batch in
            #expect(batch.count <= 256)
            await collector.appendLines(batch)
            try? await Task.sleep(for: .milliseconds(1))
        }
    }
    for _ in 0..<100 {
        let lines = await collector.lines
        if lines.contains("quiet") && lines.count > 512 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    task.cancel()
    _ = await task.result
    let lines = await collector.lines
    #expect(lines.contains("quiet"))
    #expect(lines.count > 512)
}

@Test func unifiedBackfillAndLiveDrainTrailingNDJSON() async throws {
    let script = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: script) }
    try """
    #!/bin/sh
    printf '%s' '{"timestamp":"2026-12-07 01:40:12.345678+0000","eventMessage":"Γ"}'
    """.write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let source = SystemUnifiedLogStreamer(logExecutablePath: script.path)
    let backfill = await source.fetchRecentEntries(pid: 123)
    #expect(backfill.entries.map(\.message) == ["Γ"])
    var events: [UnifiedLogStreamEvent] = []
    for await event in source.streamLiveEntries(pid: 123) { events.append(event) }
    #expect(events == backfill.entries.map(UnifiedLogStreamEvent.entry))
}

@Test(arguments: [true, false])
func fileRotationRearmsAndPreservesSplitBytes(notifications: Bool) async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    try Data("start\n".utf8).write(to: url)
    let tailer = DiskFileLogTailer(pollInterval: 0.04, notifications: notifications)
    let collector = LineCollector()
    let task = Task {
        await tailer.consumeFile(path: url.path) { event in
            if case let .lines(lines) = event { await collector.appendLines(lines) }
        }
    }
    defer { task.cancel() }
    func waitForCount(_ n: Int) async throws {
        for _ in 0..<100 {
            if await collector.lines.count >= n { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Missing file records")
    }
    try await waitForCount(1)
    try Data("rotated\n".utf8).write(to: url, options: .atomic)
    try await waitForCount(2)
    let file = try FileHandle(forWritingTo: url)
    defer { try? file.close() }
    try file.seekToEnd()
    for b in "Γ\r\n".utf8 {
        try file.write(contentsOf: Data([b]))
        try await Task.sleep(for: .milliseconds(60))
    }
    try await waitForCount(3)
    #expect(await collector.lines == ["start", "rotated", "Γ"])
}
