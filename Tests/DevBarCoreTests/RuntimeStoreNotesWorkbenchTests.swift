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

    let ordered = store.displayedLogEntries
    let expectedText = ordered.map { store.formatLogEntryForNotes($0) }.joined(separator: "\n")
    store.selectedLogEntryIDs = Set(ordered.reversed().map(\.sequence))
    store.sendLogEntriesToNotes()
    #expect(store.consoleDetailTab == .notes)
    #expect(store.documents.snapshot.count == 1)
    let note = try #require(store.documents.snapshot.first)
    #expect(note.message == expectedText)
    #expect(note.message.contains("[\(ordered[0].formattedTimestamp)]"))
    #expect(note.message.contains("{\"status\":500}"))
    #expect(note.message.contains("[\(ordered[1].formattedTimestamp)]"))
    #expect(note.message.contains("second"))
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

@MainActor
@Test func runtimeStoreSendToNotesPreservesTimestampAndServiceLabelInSingleAndContextTransfers() async throws {
    let notesStore = LogNotesStore.inMemoryStore()
    let probe = SpyWorkbenchPortProbe()
    let unified = MockWorkbenchUnifiedLogStreamer()
    let base = Date(timeIntervalSince1970: 1_700_000_000)
    probe.samples = [
        RawProcessSample(
            process: RawProcessInfo(
                pid: 950,
                ppid: 1,
                pgid: 950,
                uid: 501,
                name: "rest-api",
                executablePath: "/usr/bin/python3",
                workingDirectory: "/tmp/rest-api",
                commandLine: "python3 server.py"
            )
        )
    ]
    unified.recentByPID[950] = [
        UnifiedLogEntryPayload(timestamp: base, severity: .info, message: "line 1"),
        UnifiedLogEntryPayload(timestamp: base.addingTimeInterval(1), severity: .error, message: "boom"),
        UnifiedLogEntryPayload(timestamp: base.addingTimeInterval(2), severity: .info, message: "line 3")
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

    await store.refreshNow()
    store.openConsole(for: .hostProcess(pid: 950))
    try await waitUntil { store.displayedLogEntries.count == 3 }

    let rows = store.displayedLogEntries
    let expectedLabel = store.selectedLogTargets.first?.serviceLabel
    #expect(expectedLabel == "rest-api")

    store.sendLogEntriesToNotes(entrySequenceOverride: rows[1].sequence)
    #expect(store.documents.text == "[\(rows[1].formattedTimestamp)] [rest-api] [\(rows[1].source.shortBadgeLabel)] [\(rows[1].severity.displayName)] boom")
    #expect(store.documents.hasText == true)

    var aiNotesMarkdown = ""
    store.exportNotesToAI(clipboardWriter: { aiNotesMarkdown = $0 })
    #expect(aiNotesMarkdown.contains("# Porthole Log Context"))
    #expect(aiNotesMarkdown.contains("## Selected Services"))
    #expect(aiNotesMarkdown.contains("### rest-api"))
    #expect(aiNotesMarkdown.contains("- Target: PID 950"))
    #expect(aiNotesMarkdown.contains("- Command: `python3 server.py`"))
    #expect(aiNotesMarkdown.contains("- Working Directory: `/tmp/rest-api`"))
    #expect(aiNotesMarkdown.contains("[\(rows[1].formattedTimestamp)] [rest-api] [\(rows[1].source.shortBadgeLabel)] [\(rows[1].severity.displayName)] boom"))

    store.documents.clearAll()
    #expect(store.documents.hasText == false)
    store.consoleDetailTab = .logs
    store.sendLogEntryWithContextToNotes(entrySequence: rows[1].sequence, radius: 1)
    let expectedContext = rows.map { "[\($0.formattedTimestamp)] [rest-api] [\($0.source.shortBadgeLabel)] [\($0.severity.displayName)] \($0.message)" }.joined(separator: "\n")
    #expect(store.documents.text == expectedContext)

    // Dragged text selection matches right-click Copy
    store.documents.clearAll()
    store.consoleDetailTab = .logs
    store.activeLogTextSelectionProvider = { "dragged exact snippet" }
    store.sendLogEntriesToNotes(entrySequenceOverride: rows[0].sequence)
    #expect(store.documents.text == "dragged exact snippet")
    store.stop()
}
