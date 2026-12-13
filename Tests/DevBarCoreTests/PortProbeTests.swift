import Darwin
import Foundation
import Testing
@testable import DevBarCore

@Test func portProbeDetectsSpawnedLocalEphemeralTCPListenerPIDAndCwd() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-probe-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // Spawn a child python3 process that binds an ephemeral TCP listener on 127.0.0.1,
    // prints the chosen port, and waits until terminated.
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = [
        "-u", "-c",
        """
        import socket, time
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        s.bind(('127.0.0.1', 0))
        s.listen(5)
        print(s.getsockname()[1], flush=True)
        time.sleep(30)
        """
    ]
    process.currentDirectoryURL = tempDir
    let outPipe = Pipe()
    process.standardOutput = outPipe
    process.standardError = Pipe()
    try process.run()
    defer {
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
    }

    // Read the single line containing the ephemeral port
    var portString = ""
    let handle = outPipe.fileHandleForReading
    while !portString.contains("\n") {
        let chunk = handle.availableData
        if chunk.isEmpty { break }
        portString += String(data: chunk, encoding: .utf8) ?? ""
    }
    let boundPort = try #require(UInt16(portString.trimmingCharacters(in: .whitespacesAndNewlines)))
    let expectedPID = process.processIdentifier
    let expectedCwd = CanonicalPath.resolve(tempDir.path)

    let probe = PortProbe()
    let samples = probe.scanListeners()
    let matched = try #require(samples.first { $0.port == boundPort && $0.process.pid == expectedPID })

    #expect(matched.port == boundPort)
    #expect(matched.process.pid == expectedPID)
    #expect(matched.process.workingDirectory == expectedCwd)
    #expect(matched.process.memoryBytes > 0)
    #expect(matched.process.name.lowercased().contains("python"))
    #expect((matched.process.startTimeMicros ?? 0) > 0)
    let inspected = probe.inspectProcess(pid: expectedPID)
    #expect(inspected?.startTimeMicros == matched.process.startTimeMicros)
}

@Test func portProbeScanAllProcessesIncludesCurrentAndNonListeningChildProcesses() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-all-procs-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // Spawn a child python3 process that does NOT listen on any TCP port
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = ["-u", "-c", "import time; print('READY', flush=True); time.sleep(30)"]
    process.currentDirectoryURL = tempDir
    let outPipe = Pipe()
    process.standardOutput = outPipe
    process.standardError = Pipe()
    try process.run()
    defer {
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
    }

    var readyLine = ""
    while !readyLine.contains("\n") {
        let chunk = outPipe.fileHandleForReading.availableData
        if chunk.isEmpty { break }
        readyLine += String(data: chunk, encoding: .utf8) ?? ""
    }

    let probe = PortProbe()
    let all1 = probe.scanAllProcesses()
    let selfPID = getpid()
    let childPID = process.processIdentifier

    #expect(all1.contains { $0.process.pid == selfPID })
    let childSample = try #require(all1.first { $0.process.pid == childPID })
    #expect(childSample.process.workingDirectory == CanonicalPath.resolve(tempDir.path))
    #expect(childSample.process.name.lowercased().contains("python"))

    // Verify root-owned launchd (PID 1) is preserved even when cmdline/cwd are restricted
    let launchd = all1.first { $0.process.pid == 1 }
    if let launchd {
        #expect(launchd.process.uid == 0)
        #expect(!launchd.process.name.isEmpty)
    }

    // Calling scanListeners() then scanAllProcesses() should keep isolated CPU delta state
    _ = probe.scanListeners()
    try await Task.sleep(nanoseconds: 50_000_000)
    let all2 = probe.scanAllProcesses()
    #expect(all2.contains { $0.process.pid == childPID })
}

@Test func portProbeInspectOpenFilesDetectsRedirectedStdoutAndOpenLogFile() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-open-fds-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let stdoutLog = tempDir.appendingPathComponent("stdout.log")
    let extraLog = tempDir.appendingPathComponent("worker.log")
    FileManager.default.createFile(atPath: stdoutLog.path, contents: nil)
    FileManager.default.createFile(atPath: extraLog.path, contents: nil)

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = [
        "-u", "-c",
        """
        import sys, time
        extra = open('\(extraLog.path)', 'a')
        print('stdout-ready', flush=True)
        extra.write('worker-ready\\n')
        extra.flush()
        time.sleep(30)
        """
    ]
    let outHandle = try FileHandle(forWritingTo: stdoutLog)
    let nullHandle = try FileHandle(forWritingTo: URL(fileURLWithPath: "/dev/null"))
    process.standardOutput = outHandle
    process.standardError = nullHandle
    try process.run()
    try? outHandle.close()
    try? nullHandle.close()
    defer {
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
    }

    // Wait briefly for python to write both lines and open extraLog
    for _ in 0..<40 {
        let content = (try? String(contentsOf: extraLog, encoding: .utf8)) ?? ""
        if content.contains("worker-ready") { break }
        try await Task.sleep(nanoseconds: 25_000_000)
    }

    let probe = PortProbe()
    let openFiles = probe.inspectOpenFiles(pid: process.processIdentifier)

    let fd1 = try #require(openFiles.first { $0.fd == 1 })
    #expect(fd1.kind == .regularFile)
    #expect(CanonicalPath.resolve(fd1.path) == CanonicalPath.resolve(stdoutLog.path))

    let fd2 = try #require(openFiles.first { $0.fd == 2 })
    #expect(fd2.kind == .characterDevice)
    #expect(fd2.path == "/dev/null")

    #expect(openFiles.contains {
        $0.kind == .regularFile && CanonicalPath.resolve($0.path) == CanonicalPath.resolve(extraLog.path)
    })
}
