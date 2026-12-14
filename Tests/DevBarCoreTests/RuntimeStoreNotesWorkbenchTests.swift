import Foundation
import Testing
@testable import DevBarCore

private struct InMemoryWorkbenchPrefsStore: PreferencesPersisting {
    func load() -> AppPreferences { AppPreferences() }
    func save(_ preferences: AppPreferences) throws {}
}

private final class SpyWorkbenchPortProbe: PortProbing, @unchecked Sendable {
    var samples: [RawProcessSample] = []
    func scanListeners() -> [RawPortSample] { [] }
    func inspectProcess(pid: Int32) -> RawProcessInfo? { samples.first { $0.process.pid == pid }?.process }
    func scanAllProcesses() -> [RawProcessSample] { samples }
    func inspectOpenFiles(pid: Int32) -> [ProcessOpenFile] { [] }
}

private final class MockWorkbenchUnifiedLogStreamer: UnifiedLogStreaming, @unchecked Sendable {
    private let lock = NSLock()
    var recentByPID: [Int32: [UnifiedLogEntryPayload]] = [:]
    var continuationsByPID: [Int32: AsyncStream<UnifiedLogStreamEvent>.Continuation] = [:]

    func fetchRecentEntries(pid: Int32, lastWindow: String) async -> (entries: [UnifiedLogEntryPayload], statusNote: String?) {
        let entries = lock.withLock { recentByPID[pid] ?? [] }
        return (entries, nil)
    }

    func streamLiveEntries(pid: Int32) -> AsyncStream<UnifiedLogStreamEvent> {
        AsyncStream { continuation in
            self.lock.lock()
            self.continuationsByPID[pid] = continuation
            self.lock.unlock()
            continuation.onTermination = { _ in
                self.lock.lock()
                self.continuationsByPID.removeValue(forKey: pid)
                self.lock.unlock()
            }
        }
    }

    func hasContinuation(forPID pid: Int32) -> Bool {
        lock.withLock { continuationsByPID[pid] != nil }
    }
}

@MainActor
private func waitUntil(_ label: String = "condition", _ condition: () -> Bool) async throws {
    for _ in 0..<250 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("Timed out waiting for: \(label)")
    try #require(condition())
}

@MainActor
@Test func runtimeStoreSendsOrderedPlainTextWithoutLiveReferences() async throws {
    let notesStore = LogNotesStore.inMemoryStore()
    let probe = SpyWorkbenchPortProbe()
    let unified = MockWorkbenchUnifiedLogStreamer()
    let base = Date(timeIntervalSince1970: 1_700_000_000)
    unified.recentByPID[901] = [
        UnifiedLogEntryPayload(timestamp: base, severity: .error, message: #"{"status":500}"#),
        UnifiedLogEntryPayload(timestamp: base.addingTimeInterval(1), severity: .info, message: "second")
    ]
    let logService = ProcessLogService(portProbe: probe, unifiedLogStreamer: unified, flushInterval: 0.005)

    let store = RuntimeStore(
        preferencesStore: InMemoryWorkbenchPrefsStore(),
        notesStore: notesStore,
        portProbe: probe,
        processLogService: logService,
        dateProvider: { base }
    )
    store.processLogsOnly = false
    store.setConsoleWindowOpen(true)
    defer { store.setConsoleWindowOpen(false) }
    store.openConsole(for: .hostProcess(pid: 901))
    try await waitUntil { store.displayedLogEntries.count == 2 }

    store.selectedLogEntryIDs = Set(store.displayedLogEntries.reversed().map(\.sequence))
    store.sendLogEntriesToNotes()
    #expect(store.consoleDetailTab == .notes)
    #expect(store.documents.snapshot.count == 1)
    let note = try #require(store.documents.snapshot.first)
    #expect(note.message == "{\"status\":500}\nsecond")
    #expect(note.sourceSessionID == nil)
    #expect(note.sourceSequence == nil)
    store.documents.attach(read: { "changed" }, replace: { _ in })
    store.documents.changed()
    store.clearConsoleLogs()
    store.openConsole(for: .hostProcess(pid: 902))
    try await waitUntil { unified.hasContinuation(forPID: 902) }
    #expect(store.documents.snapshot.first?.message == "changed")
    store.stop()
    #expect(notesStore.load() == store.documents.snapshot)
}
