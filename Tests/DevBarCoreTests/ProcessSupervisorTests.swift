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
