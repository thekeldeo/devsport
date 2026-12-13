import Foundation
import Testing
@testable import DevBarCore

@Test func standardStreamAttachmentClassifiesRegularFileTTYNullAndPipe() {
    #expect(
        StandardStreamAttachment.classify(
            ProcessOpenFile(fd: 1, kind: .regularFile, path: "/tmp/worker.out")
        ) == .regularFile(path: "/tmp/worker.out")
    )
    #expect(
        StandardStreamAttachment.classify(
            ProcessOpenFile(fd: 1, kind: .characterDevice, path: "/dev/ttys004")
        ) == .tty(path: "/dev/ttys004")
    )
    #expect(
        StandardStreamAttachment.classify(
            ProcessOpenFile(fd: 2, kind: .characterDevice, path: "/dev/null")
        ) == .nullDevice
    )
    #expect(
        StandardStreamAttachment.classify(
            ProcessOpenFile(fd: 1, kind: .pipe, path: "")
        ) == .pipeOrSocket
    )
    #expect(
        StandardStreamAttachment.classify(
            ProcessOpenFile(fd: 2, kind: .socket, path: "")
        ) == .pipeOrSocket
    )
    #expect(StandardStreamAttachment.classify(nil) == .unavailable)
}

@Test func descriptorInspectionDiscoversReadableLogTargetsAndAttachedTTY() {
    // 1. Redirected stdout + open ~/Library/Logs/MyApp/app.log + unreadable /var/log/secret.log
    let files: [ProcessOpenFile] = [
        ProcessOpenFile(fd: 1, kind: .regularFile, path: "/tmp/worker.out"),
        ProcessOpenFile(fd: 2, kind: .regularFile, path: "/tmp/worker.out"), // duplicate path
        ProcessOpenFile(fd: 5, kind: .regularFile, path: "/Users/dev/Library/Logs/MyApp/app.log"),
        ProcessOpenFile(fd: 6, kind: .regularFile, path: "/var/log/secret.log"),
        ProcessOpenFile(fd: 7, kind: .regularFile, path: "/Users/dev/project/package.json")
    ]
    let readableSet: Set<String> = [
        "/tmp/worker.out",
        "/Users/dev/Library/Logs/MyApp/app.log",
        "/Users/dev/project/package.json"
    ]
    let inspection = ProcessLogDescriptorInspection.inspect(openFiles: files) { path in
        readableSet.contains(path)
    }

    #expect(inspection.stdout == .regularFile(path: "/tmp/worker.out"))
    #expect(inspection.stderr == .regularFile(path: "/tmp/worker.out"))
    #expect(inspection.attachedTTYPath == nil)
    #expect(inspection.readableLogFilePaths == [
        "/tmp/worker.out",
        "/Users/dev/Library/Logs/MyApp/app.log"
    ])

    // 2. External terminal TTY on FD 1 and FD 2 with no disk logs
    let ttyFiles: [ProcessOpenFile] = [
        ProcessOpenFile(fd: 1, kind: .characterDevice, path: "/dev/ttys004"),
        ProcessOpenFile(fd: 2, kind: .characterDevice, path: "/dev/ttys004")
    ]
    let ttyInspection = ProcessLogDescriptorInspection.inspect(openFiles: ttyFiles) { _ in true }
    #expect(ttyInspection.stdout == .tty(path: "/dev/ttys004"))
    #expect(ttyInspection.stderr == .tty(path: "/dev/ttys004"))
    #expect(ttyInspection.attachedTTYPath == "/dev/ttys004")
    #expect(ttyInspection.readableLogFilePaths.isEmpty)
}

@Test func systemProcessAndConsoleTargetModelsFormatAndRoundTrip() throws {
    let proc = SystemProcess(
        pid: 4821,
        ppid: 1,
        pgid: 4821,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        commandLine: "node server.js",
        workingDirectory: "/tmp/app",
        cpuPercent: 12.34,
        memoryBytes: 256 * 1024 * 1024,
        listeningPorts: [8080, 3000, 3000],
        isSupervised: true
    )
    #expect(proc.id == 4821)
    #expect(proc.listeningPorts == [3000, 8080])
    #expect(proc.formattedMemory == "256 MB")
    #expect(proc.formattedCPU == "12.3%")
    #expect(proc.isOwnedByCurrentUser(501))
    #expect(!proc.isOwnedByCurrentUser(502))
    #expect(proc.ownerLabel(currentUID: 501) == "user (501)")

    let target1 = ConsoleTarget.hostProcess(pid: 4821)
    let target2 = ConsoleTarget.container(containerID: "c123", projectName: "app", serviceName: "postgres")
    #expect(target1.id == "pid:4821")
    #expect(target1.pid == 4821)
    #expect(target1.containerID == nil)
    #expect(target2.id == "container:c123")
    #expect(target2.pid == nil)
    #expect(target2.containerID == "c123")

    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    #expect(try decoder.decode(SystemProcess.self, from: encoder.encode(proc)) == proc)
    #expect(try decoder.decode(ConsoleTarget.self, from: encoder.encode(target1)) == target1)
    #expect(try decoder.decode(ConsoleTarget.self, from: encoder.encode(target2)) == target2)
}

@Test func consoleSidebarItemAndDragPayloadRoundTrip() throws {
    let projectID = UUID()
    let processID = UUID()
    let items: [ConsoleSidebarItem] = [
        .savedProcess(projectID: projectID, processID: processID),
        .hostProcess(pid: 4821),
        .container(containerID: "c1", projectName: "saas", serviceName: "postgres")
    ]

    #expect(items[0].consoleTarget == nil)
    #expect(items[0].savedProcessIDs?.projectID == projectID)
    #expect(items[0].savedProcessIDs?.processID == processID)
    #expect(items[1].consoleTarget == .hostProcess(pid: 4821))
    #expect(items[1].hostPID == 4821)
    #expect(items[2].consoleTarget == .container(containerID: "c1", projectName: "saas", serviceName: "postgres"))

    let payload = ConsoleDragPayload(items: items)
    let data = try JSONEncoder().encode(payload)
    let decoded = try JSONDecoder().decode(ConsoleDragPayload.self, from: data)
    #expect(decoded == payload)
}

@Test func ignoredProcessRuleNormalizedMatchingAndFallback() throws {
    let webNode = SystemProcess(
        pid: 100,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        commandLine: "  pnpm   dev  ",
        workingDirectory: "/tmp/app/web/"
    )
    let apiNode = SystemProcess(
        pid: 101,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        commandLine: "node server.js",
        workingDirectory: "/tmp/app/api"
    )
    let fallbackExecProc = SystemProcess(
        pid: 102,
        name: "redis-server",
        executablePath: "/opt/homebrew/bin/redis-server",
        commandLine: nil,
        workingDirectory: nil
    )
    let bareProc = SystemProcess(
        pid: 103,
        name: "WindowServer",
        executablePath: nil,
        commandLine: nil,
        workingDirectory: nil
    )

    let webRule = IgnoredProcessRule.from(process: webNode)
    #expect(webRule.matches(webNode))
    #expect(!webRule.matches(apiNode))
    #expect(!webRule.matches(containerProjectName: "saas", serviceName: "web"))

    // Normalized trailing slash & whitespace still matches
    let unnormalizedRule = IgnoredProcessRule.hostProcess(
        processName: " node ",
        commandLine: "pnpm dev",
        workingDirectory: "/tmp/app/web"
    )
    #expect(unnormalizedRule.id == webRule.id)
    #expect(unnormalizedRule.matches(webNode))

    // ExecutablePath fallback when commandLine is nil
    let execRule = IgnoredProcessRule.from(process: fallbackExecProc)
    #expect(execRule.matches(fallbackExecProc))
    #expect(!execRule.matches(apiNode))

    // Name-only fallback when both workingDirectory and commandLine are empty
    let bareRule = IgnoredProcessRule.from(process: bareProc)
    #expect(bareRule.matches(bareProc))
    #expect(!bareRule.matches(webNode))

    // Container rule matching
    let containerRule = IgnoredProcessRule.from(containerProjectName: "my-saas", serviceName: "postgres")
    #expect(containerRule.matches(containerProjectName: "my-saas", serviceName: "postgres"))
    #expect(!containerRule.matches(containerProjectName: "my-saas", serviceName: "redis"))
    #expect(!containerRule.matches(webNode))

    let encoded = try JSONEncoder().encode([webRule, containerRule])
    let decoded = try JSONDecoder().decode([IgnoredProcessRule].self, from: encoded)
    #expect(decoded == [webRule, containerRule])
}

@Test func consoleDetailTabAndLogNoteEntrySnapshotConstruction() {
    #expect(ConsoleDetailTab.allCases == [.logs, .notes])
    #expect(ConsoleDetailTab.logs.displayName == "Logs")
    #expect(ConsoleDetailTab.notes.displayName == "Notes")

    let ts = Date(timeIntervalSince1970: 1_700_000_000.123)
    let captured = Date(timeIntervalSince1970: 1_700_000_005.000)
    let sessionID = UUID()
    let logEntry = LogEntry(
        sequence: 42,
        timestamp: ts,
        source: .docker,
        severity: .error,
        subsystem: "api.http",
        category: "request",
        message: "GET /v1/users {\"status\":500}",
        targetID: "container:c1",
        serviceLabel: nil,
        serviceColorIndex: nil
    )

    let note = LogNoteEntry(
        entry: logEntry,
        capturedAt: captured,
        serviceLabel: "app/api",
        serviceColorIndex: 2,
        sourceSessionID: sessionID,
        sourceClearEpoch: 3
    )

    #expect(note.capturedAt == captured)
    #expect(note.entryTimestamp == ts)
    #expect(note.formattedTimestamp == logEntry.formattedTimestamp)
    #expect(note.source == .docker)
    #expect(note.severity == .error)
    #expect(note.subsystem == "api.http")
    #expect(note.category == "request")
    #expect(note.message == logEntry.message)
    #expect(note.targetID == "container:c1")
    #expect(note.serviceLabel == "app/api")
    #expect(note.serviceColorIndex == 2)
    #expect(note.annotation == "")
    #expect(note.expandNestedJSON == true)
    #expect(note.sourceSessionID == sessionID)
    #expect(note.sourceClearEpoch == 3)
    #expect(note.sourceSequence == 42)

    let manual = LogNoteEntry(
        entryTimestamp: ts,
        source: .supervised,
        message: "plain message"
    )
    #expect(manual.formattedTimestamp == LogTimestampFormatter.format(ts))
    #expect(manual.severity == .default)
    #expect(manual.sourceSequence == nil)
    #expect(manual.sourceClearEpoch == 0)
}

@Test func logNoteTimingFormatterComputesConsecutiveBaselineAndScratchpadDeltas() {
    let base = Date(timeIntervalSince1970: 1_700_000_000)
    let log1 = LogNoteEntry(entryTimestamp: base, source: .supervised, message: "one")
    let scratch = LogNoteEntry(entryTimestamp: base.addingTimeInterval(0.050), source: .supervised, message: "hypothesis", origin: .scratchpad)
    let log2 = LogNoteEntry(entryTimestamp: base.addingTimeInterval(0.014), source: .supervised, message: "two")
    let log3 = LogNoteEntry(entryTimestamp: base.addingTimeInterval(1.434), source: .supervised, message: "three")
    let logEarlier = LogNoteEntry(entryTimestamp: base.addingTimeInterval(1.184), source: .supervised, message: "four")

    let notes = [log1, scratch, log2, log3, logEarlier]

    // Consecutive deltas omit first log note and skip scratchpad note
    let consecutive = LogNoteTimingFormatter.computeTimings(for: notes, baselineNoteID: nil)
    #expect(consecutive[log1.id] == nil)
    #expect(consecutive[scratch.id] == nil)
    #expect(consecutive[log2.id]?.badgeText == "+14ms")
    #expect(consecutive[log3.id]?.badgeText == "+1.42s")
    #expect(consecutive[logEarlier.id]?.badgeText == "-250ms")

    // Baseline pinned to log2
    let baselineLog2 = LogNoteTimingFormatter.computeTimings(for: notes, baselineNoteID: log2.id)
    #expect(baselineLog2[log2.id]?.badgeText == "Baseline (0ms)")
    #expect(baselineLog2[log2.id]?.isBaseline == true)
    #expect(baselineLog2[log1.id]?.badgeText == "-14ms")
    #expect(baselineLog2[log3.id]?.badgeText == "+1.42s")
    #expect(baselineLog2[scratch.id] == nil)

    // Scratchpad explicitly pinned as baseline shows Baseline (0ms) and anchors log notes
    let baselineScratch = LogNoteTimingFormatter.computeTimings(for: notes, baselineNoteID: scratch.id)
    #expect(baselineScratch[scratch.id]?.badgeText == "Baseline (0ms)")
    #expect(baselineScratch[log1.id]?.badgeText == "-50ms")
    #expect(baselineScratch[log3.id]?.badgeText == "+1.38s")
}
