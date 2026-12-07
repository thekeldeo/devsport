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
