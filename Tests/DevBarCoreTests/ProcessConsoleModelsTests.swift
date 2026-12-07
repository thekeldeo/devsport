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
