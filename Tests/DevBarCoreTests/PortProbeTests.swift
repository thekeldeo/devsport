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
}
