import Foundation
import Testing
@testable import DevBarCore

private struct PipeProbe: PortProbing {
    func scanListeners() -> [RawPortSample] { [] }
    func inspectProcess(pid: Int32) -> RawProcessInfo? { nil }
    func inspectOpenFiles(pid: Int32) -> [ProcessOpenFile] { [] }
}

@Test func realPipeBurstRetainsFinalUnterminatedLine() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let supervisor = ProcessSupervisor(portProbe: PipeProbe(), shellPathOverride: "/bin/sh", shellFlag: "-c")
    let service = ProcessLogService(portProbe: PipeProbe())
    await supervisor.setOutputHandler { id, startedAt, lines, total in
        await service.appendSupervisedOutput(id: id, startedAt: startedAt, lines: lines, total: total)
    }
    let process = try await supervisor.launchSupervised(
        command: "while [ ! -f ready ]; do sleep 0.01; done; /usr/bin/awk 'BEGIN { for(i=1; i<50000; ++i) print i; printf \"50000\" }'",
        workingDirectory: root.path)
    let pid = try #require(process.pid)
    await service.selectTargets([ProcessLogTargetDescriptor(target: .hostProcess(pid: pid), targetID: "pid:\(pid)",
        serviceLabel: "pipe", colorIndex: 0)], supervisedProcesses: [process])
    let start = ContinuousClock.now
    try Data().write(to: root.appendingPathComponent("ready"))
    for _ in 0..<2000 {
        if await supervisor.allSupervisedProcesses().first?.state == .exited { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    let elapsed = start.duration(to: .now)
    let final = await supervisor.allSupervisedProcesses()
    #expect(final.first?.state == .exited)
    await service.notifySupervisedProcesses(final)
    for _ in 0..<200 {
        if await service.currentSnapshot().entries.last?.message == "50000" { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    let actual = await service.currentSnapshot().entries.map(\.message)
    #expect(actual == (45001...50000).map(String.init))
    #expect(final.first?.logLines == (48001...50000).map(String.init))
    print("real burst exit", elapsed, "peak pending records", await service.pendingHighWater)
    await service.stop()
}
