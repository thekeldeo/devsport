import Darwin
import Foundation
import Testing
@testable import DevBarCore

@Test func processSupervisorTerminatesProcessGroupCleanlyWithoutEscalation() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-sup-clean-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let probe = PortProbe()
    // Use -lc in unit test so user .zshrc noise cannot interfere with port stdout assertions,
    // while exercising the exact session/pgrp spawn + signal machinery.
    let supervisor = ProcessSupervisor(portProbe: probe, shellPathOverride: "/bin/zsh", shellFlag: "-lc")

    // Spawn a parent shell + child python TCP listener inside a dedicated process group
    let launched = try await supervisor.launchSupervised(
        command: """
        /usr/bin/python3 -u -c "import socket, time; s=socket.socket(); s.bind(('127.0.0.1', 0)); s.listen(5); print('PORT=' + str(s.getsockname()[1]), flush=True); time.sleep(30)"
        """,
        workingDirectory: tempDir.path
    )

    var boundPort: UInt16?
    for _ in 0..<40 {
        if let current = await supervisor.supervisedProcess(id: launched.id) {
            for line in current.logLines where line.hasPrefix("PORT=") {
                boundPort = UInt16(line.dropFirst("PORT=".count))
            }
        }
        if let p = boundPort, probe.scanListeners().contains(where: { $0.port == p }) {
            break
        }
        try await Task.sleep(nanoseconds: 50_000_000)
    }

    let portNum = try #require(boundPort)
    let rawSample = try #require(probe.scanListeners().first { $0.port == portNum })
    let rootPID = try #require(launched.pid)

    let outcome = await supervisor.terminateTargets(
        pid: rawSample.process.pid,
        rootPID: rootPID,
        pgid: launched.pgid ?? rootPID,
        port: portNum,
        gracePeriod: 3.0
    )

    #expect(!outcome.escalatedToSIGKILL)
    #expect(outcome.portReleased)
    #expect(!probe.scanListeners().contains { $0.port == portNum })
}

@Test func processSupervisorEscalatesToSIGKILLWhenProcessIgnoresSIGTERM() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-sup-kill-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let probe = PortProbe()
    let supervisor = ProcessSupervisor(portProbe: probe, shellPathOverride: "/bin/zsh", shellFlag: "-lc")

    // Python listener that explicitly ignores SIGTERM
    let launched = try await supervisor.launchSupervised(
        command: """
        /usr/bin/python3 -u -c "import signal, socket, time; signal.signal(signal.SIGTERM, signal.SIG_IGN); s=socket.socket(); s.bind(('127.0.0.1', 0)); s.listen(5); print('PORT=' + str(s.getsockname()[1]), flush=True); time.sleep(30)"
        """,
        workingDirectory: tempDir.path
    )

    var boundPort: UInt16?
    for _ in 0..<40 {
        if let current = await supervisor.supervisedProcess(id: launched.id) {
            for line in current.logLines where line.hasPrefix("PORT=") {
                boundPort = UInt16(line.dropFirst("PORT=".count))
            }
        }
        if let p = boundPort, probe.scanListeners().contains(where: { $0.port == p }) {
            break
        }
        try await Task.sleep(nanoseconds: 50_000_000)
    }

    let portNum = try #require(boundPort)
    let rawSample = try #require(probe.scanListeners().first { $0.port == portNum })
    let rootPID = try #require(launched.pid)

    let outcome = await supervisor.terminateTargets(
        pid: rawSample.process.pid,
        rootPID: rootPID,
        pgid: launched.pgid ?? rootPID,
        port: portNum,
        gracePeriod: 0.35
    )

    #expect(outcome.escalatedToSIGKILL)
    #expect(outcome.portReleased)
    #expect(!probe.scanListeners().contains { $0.port == portNum })
}

@Test func processSupervisorLoginShellRelaunchTruncatesLogBufferToDefaultCapacity() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-sup-logs-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // Default supervisor uses $SHELL -lic and default 2,000-line capacity
    let supervisor = ProcessSupervisor()
    let totalLines = SupervisedProcess.defaultLogCapacity + 120
    let launched = try await supervisor.launchSupervised(
        command: "/usr/bin/python3 -c 'for i in range(1, \(totalLines + 1)): print(f\"LOG_LINE_{i}\")'",
        workingDirectory: tempDir.path,
        port: 3999
    )

    var finalProc: SupervisedProcess?
    for _ in 0..<60 {
        if let current = await supervisor.supervisedProcess(id: launched.id),
           current.state == .exited || current.state == .failed {
            finalProc = current
            break
        }
        try await Task.sleep(nanoseconds: 50_000_000)
    }

    let finished = try #require(finalProc)
    #expect(SupervisedProcess.defaultLogCapacity == 2_000)
    #expect(finished.logLines.count == SupervisedProcess.defaultLogCapacity)
    #expect(finished.logLines.last == "LOG_LINE_\(totalLines)")
    #expect(finished.logLines.contains("LOG_LINE_121"))
    #expect(!finished.logLines.contains("LOG_LINE_120"))
}

@Test func processSupervisorTargetedTerminateAndBatchStopWorkCleanly() async throws {
    let tempDirA = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-sup-batch-a-\(UUID().uuidString)", isDirectory: true)
    let tempDirB = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-sup-batch-b-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDirA, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: tempDirB, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(at: tempDirA)
        try? FileManager.default.removeItem(at: tempDirB)
    }

    let supervisor = ProcessSupervisor(portProbe: PortProbe(), shellPathOverride: "/bin/zsh", shellFlag: "-lc")

    let procA = try await supervisor.launchSupervised(
        command: "/usr/bin/python3 -c \"import time; time.sleep(30)\"",
        workingDirectory: tempDirA.path
    )
    let procB = try await supervisor.launchSupervised(
        command: "/usr/bin/python3 -c \"import time; time.sleep(30)\"",
        workingDirectory: tempDirB.path
    )
    let procC = try await supervisor.launchSupervised(
        command: "/usr/bin/python3 -c \"import time; time.sleep(30)\"",
        workingDirectory: tempDirB.path
    )

    let foundB = await supervisor.supervisedProcess(
        workspacePath: tempDirB.path,
        command: "/usr/bin/python3 -c \"import time; time.sleep(30)\"",
        port: nil
    )
    #expect(foundB != nil)
    #expect(await supervisor.activeSupervisedProcesses().count == 3)

    // Single-process targeted stop leaves the other two running
    let singleOutcome = await supervisor.terminateSupervised(id: procA.id, gracePeriod: 1.0)
    #expect(singleOutcome?.portReleased == true)
    let afterSingle = await supervisor.activeSupervisedProcesses()
    #expect(Set(afterSingle.map(\.id)) == Set([procB.id, procC.id]))

    // Batch stop terminates remaining processes in the project
    let batchOutcomes = await supervisor.terminateSupervised(ids: [procB.id, procC.id], gracePeriod: 1.0)
    #expect(batchOutcomes.count == 2)
    #expect(batchOutcomes[procB.id]?.portReleased == true)
    #expect(batchOutcomes[procC.id]?.portReleased == true)
    #expect(await supervisor.activeSupervisedProcesses().isEmpty)

    // Terminating an unknown ID returns nil
    let missingOutcome = await supervisor.terminateSupervised(id: "missing-id", gracePeriod: 0.2)
    #expect(missingOutcome == nil)
}

@Test(arguments: ["node", "npm"], ["sh", "direct"])
func supervisedNodeCapturesBothStreams(tool: String, shellName: String) async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let executable = directory.appendingPathComponent(tool)
    let body = tool == "npm" ? "echo build\necho diagnostic >&2\necho done" : "printf failure >&2\nexit 7"
    try "#!/bin/sh\n\(body)\n".write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    let shell = directory.appendingPathComponent(shellName)
    let noise = shellName == "sh" ? "echo shell-noise\necho warning >&2\n" : ""
    try "#!/bin/sh\n\(noise)exec /bin/sh \"$@\"\n".write(to: shell, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shell.path)
    let supervisor = ProcessSupervisor(shellPathOverride: shell.path, shellFlag: "-c")
    let proc = try await supervisor.launchSupervised(
        command: "env MODE=test '\(executable.path)' run build", workingDirectory: directory.path
    )
    let expectedState: SupervisedProcess.State = tool == "npm" ? .exited : .failed
    for _ in 0..<100 {
        if await supervisor.supervisedProcess(id: proc.id)?.state == expectedState { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let exited = await supervisor.supervisedProcess(id: proc.id)
    #expect(exited?.state == expectedState)
    let expected = tool == "npm" ? ["build", "diagnostic", "done"] : ["failure"]
    #expect(exited?.logLines == expected)
}

@Test func nodeCommandDetection() {
    #expect(ProcessTreeResolver.usesNodeStdout("cd project && /opt/bin/node app.js"))
    #expect(!ProcessTreeResolver.usesNodeStdout("echo npm run build"))
}

@Test func buildPipePreservesOrderAndFinalUnterminatedLine() async throws {
    let supervisor = ProcessSupervisor(shellPathOverride: "/bin/sh", shellFlag: "-c")
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let npm = directory.appendingPathComponent("npm")
    let script = """
    #!/bin/sh
    i=1
    while [ "$i" -le 30000 ]; do
        echo "$i"
        echo "$((i+1))" >&2
        i=$((i+2))
    done
    printf done >&2
    """
    try script.write(to: npm, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: npm.path)
    let proc = try await supervisor.launchSupervised(command: npm.path, workingDirectory: directory.path)
    for _ in 0..<300 {
        if await supervisor.supervisedProcess(id: proc.id)?.state == .exited { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let result = try #require(await supervisor.supervisedProcess(id: proc.id))
    #expect(result.logBuffer.totalAppendedCount == 30_001)
    let expected = (28_002...30_000).map(String.init) + ["done"]
    #expect(result.logLines == expected)
}

@Test func pagedReplayMatchesArrayAfterRolloverAndCodableRoundTrip() throws {
    var state: UInt64 = 107
    for cap in [1, 127, 128, 129, 2000] {
        var ring = LogRingBuffer(capacity: cap)
        var expected: [String] = []
        var total: UInt64 = 0
        for i in 0..<120 {
            state = state &* 6364136223846793005 &+ 1
            let count = Int(state % 260)
            let batch = (0..<count).map { "\(i)-\($0)" }
            let frozen = ring
            let previous = expected
            if i.isMultiple(of: 37) {
                expected = []
                ring.clear()
            } else {
                ring.appendContents(of: batch)
                expected = Array((expected + batch).suffix(cap))
                total += UInt64(count)
            }
            #expect(frozen.lines == previous)
            #expect(ring.lines == expected)
            #expect(ring.totalAppendedCount == total)
            if i.isMultiple(of: 10) {
                let copy = try JSONDecoder().decode(LogRingBuffer.self, from: JSONEncoder().encode(ring))
                #expect(copy == ring)
                #expect(copy.hashValue == ring.hashValue)
            }
        }
    }
}
