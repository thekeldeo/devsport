import Foundation
import Testing
@testable import DevBarCore

@Test func ansiSanitizerStripsCSIAndOSCControlSequences() {
    #expect(ANSISanitizer.strip("\u{001B}[32mREADY\u{001B}[0m") == "READY")
    #expect(ANSISanitizer.strip("\u{001B}[1;31mERROR\u{001B}[0m: port \u{001B}[36m3000\u{001B}[m") == "ERROR: port 3000")
    #expect(ANSISanitizer.strip("\u{001B}]0;dev-server\u{0007}Listening on :3000") == "Listening on :3000")
    #expect(ANSISanitizer.strip("\u{001B}]8;;https://example.com\u{001B}\\Link\u{001B}]8;;\u{001B}\\") == "Link")
    #expect(ANSISanitizer.strip("line1\r\nline2\r") == "line1\nline2")
    #expect(ANSISanitizer.strip("plain log line") == "plain log line")

    let entry = LogEntry(
        sequence: 1,
        source: .supervised,
        severity: .info,
        message: "\u{001B}[32mREADY\u{001B}[0m"
    )
    #expect(entry.message == "READY")
}

@Test func unifiedLogNDJSONParserDecodesValidEntriesAndIgnoresStatusLines() {
    let ndjson = """
    Filtering the log data using "processID == 4821"
    Timestamp                       Thread     Type        Activity             PID    TTL
    {"timestamp":"2026-12-07 01:40:12.345678+0000","messageType":"Debug","subsystem":"com.example.api","category":"http","eventMessage":"GET /healthz 200"}
    {"timestamp":"2026-12-07 01:40:13.100000+0000","messageType":"Info","subsystem":"","category":" ","eventMessage":"Server ready"}
    {"timestamp":"2026-12-07 01:40:14.000000+0000","messageType":"Error","subsystem":"com.example.db","category":"pool","eventMessage":"\\u001b[31mconnection timeout\\u001b[0m"}
    {"timestamp":"2026-12-07 01:40:15.000000+0000","messageType":"Fault","eventMessage":"Fatal assertion"}
    {"timestamp":"2026-12-07 01:40:16.000000+0000","messageType":"Default","eventMessage":""}
    not-json-at-all
    """

    let parsed = UnifiedLogNDJSONParser.parseLines(ndjson)
    #expect(parsed.count == 4)

    #expect(parsed[0].severity == .debug)
    #expect(parsed[0].subsystem == "com.example.api")
    #expect(parsed[0].category == "http")
    #expect(parsed[0].message == "GET /healthz 200")

    #expect(parsed[1].severity == .info)
    #expect(parsed[1].subsystem == nil)
    #expect(parsed[1].category == nil)
    #expect(parsed[1].message == "Server ready")

    #expect(parsed[2].severity == .error)
    #expect(parsed[2].subsystem == "com.example.db")
    #expect(parsed[2].category == "pool")
    #expect(parsed[2].message == "connection timeout")

    #expect(parsed[3].severity == .fault)
    #expect(parsed[3].message == "Fatal assertion")

    #expect(LogSeverity.debug < LogSeverity.info)
    #expect(LogSeverity.info < LogSeverity.default)
    #expect(LogSeverity.default < LogSeverity.error)
    #expect(LogSeverity.error < LogSeverity.fault)
}

@Test func systemUnifiedLogStreamerHandlesRestrictedAccessAndMissingExecutableGracefully() async throws {
    let missingStreamer = SystemUnifiedLogStreamer(logExecutablePath: "/nonexistent/devbar-log-tool")
    let missingResult = await missingStreamer.fetchRecentEntries(pid: 123, lastWindow: "2m")
    #expect(missingResult.entries.isEmpty)
    #expect(missingResult.statusNote?.contains("unavailable") == true)

    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-log-fallback-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let fakeLogScript = tempDir.appendingPathComponent("fake-log.sh")
    try """
    #!/bin/zsh
    echo "log: Cannot run while sandboxed" >&2
    exit 1
    """.write(to: fakeLogScript, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeLogScript.path)

    let failingStreamer = SystemUnifiedLogStreamer(logExecutablePath: fakeLogScript.path)
    let showResult = await failingStreamer.fetchRecentEntries(pid: 999, lastWindow: "2m")
    #expect(showResult.entries.isEmpty)
    #expect(showResult.statusNote?.contains("Cannot run while sandboxed") == true)

    var streamEvents: [UnifiedLogStreamEvent] = []
    for await event in failingStreamer.streamLiveEntries(pid: 999) {
        streamEvents.append(event)
    }
    #expect(streamEvents.count == 1)
    if case let .status(msg) = streamEvents.first {
        #expect(msg.contains("Cannot run while sandboxed"))
    } else {
        Issue.record("Expected status event when log stream exits non-zero")
    }
}

@Test func ansiScannerPreservesUTF8RunsAndPartialControlSemantics() {
    let esc = "\u{1B}"
    let text = String(repeating: "👩🏽‍💻αé💡", count: 500)
    #expect(ANSISanitizer.strip(text + esc + "[38;5;14m" + text + esc + "[0m") == text + text)
    #expect(ANSISanitizer.strip("before" + esc + "(🙂after") == "beforeafter")
    #expect(ANSISanitizer.strip("a" + esc + "Ωb\r" + esc) == "aΩb")
    #expect(ANSISanitizer.strip(text + esc + "]unclosed") == text)
    #expect(ANSISanitizer.strip("α" + esc + "[31") == "α")
    #expect(ANSISanitizer.strip(esc + "[3;0" + esc + "[1m🙂") == "🙂")
}
