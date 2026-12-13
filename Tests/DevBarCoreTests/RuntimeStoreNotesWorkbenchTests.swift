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

private final class SpyWorkbenchToolLauncher: ExternalToolLaunching, @unchecked Sendable {
    private let lock = NSLock()
    var tools: [ExternalToolApp] = []
    var openedWorkspaces: [(dir: String, bundleID: String, command: String?)] = []
    var openedFiles: [(path: String, line: Int?, column: Int?, bundleID: String?)] = []

    func discoverInstalledTools() -> [ExternalToolApp] {
        lock.withLock { tools }
    }

    func openWorkspace(directoryPath: String, with tool: ExternalToolApp, command: String?) throws {
        lock.withLock { openedWorkspaces.append((directoryPath, tool.bundleIdentifier, command)) }
    }

    func openFile(filePath: String, line: Int?, column: Int?, with tool: ExternalToolApp?) throws {
        lock.withLock { openedFiles.append((filePath, line, column, tool?.bundleIdentifier)) }
    }

    func revealInFinder(directoryPath: String) throws {}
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
@Test func runtimeStorePersistsNotesAcrossRestartsAndRehydratesAnalysis() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-wb-persist-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let notesFile = tempDir.appendingPathComponent("console-notes-v1.json")
    let notesStore = LogNotesStore(jsonFileURL: notesFile)
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    let store1 = RuntimeStore(
        preferencesStore: InMemoryWorkbenchPrefsStore(),
        notesStore: notesStore,
        portProbe: SpyWorkbenchPortProbe(),
        processLogService: ProcessLogService(portProbe: SpyWorkbenchPortProbe()),
        dateProvider: { now }
    )

    let note = store1.createScratchpadNote(
        title: "Auth query",
        message: #"{"sql":"SELECT * FROM tokens WHERE id = $1","params":[99]}"#,
        annotation: "Check index usage",
        tags: ["Bug", "SQL", "bug"]
    )
    store1.toggleLogNoteCollapsed(id: note.id)
    await store1.flushLogNotesPersistence()

    // Restart into a fresh RuntimeStore instance
    let store2 = RuntimeStore(
        preferencesStore: InMemoryWorkbenchPrefsStore(),
        notesStore: LogNotesStore(jsonFileURL: notesFile),
        portProbe: SpyWorkbenchPortProbe(),
        processLogService: ProcessLogService(portProbe: SpyWorkbenchPortProbe()),
        dateProvider: { now }
    )

    #expect(store2.logNotes.count == 1)
    let restored = try #require(store2.logNotes.first)
    #expect(restored.id == note.id)
    #expect(restored.title == "Auth query")
    #expect(restored.annotation == "Check index usage")
    #expect(restored.tags == ["Bug", "SQL"])
    #expect(restored.isCollapsed == true)
    #expect(restored.origin == .scratchpad)
    #expect(store2.canJumpToLiveLog(restored) == false)

    try await waitUntil { store2.noteAnalysis(restored.id)?.embeddedRunnableSQL[0] != nil }
    #expect(store2.noteAnalysis(restored.id)?.embeddedRunnableSQL[0]?.contains("WHERE id = 99") == true)

    // Deleting persists across restart
    store2.deleteLogNote(id: restored.id)
    await store2.flushLogNotesPersistence()

    let store3 = RuntimeStore(
        preferencesStore: InMemoryWorkbenchPrefsStore(),
        notesStore: LogNotesStore(jsonFileURL: notesFile),
        portProbe: SpyWorkbenchPortProbe(),
        processLogService: ProcessLogService(portProbe: SpyWorkbenchPortProbe())
    )
    #expect(store3.logNotes.isEmpty)
}

@MainActor
@Test func runtimeStoreScratchpadEditingPasteTagsCollapseAndIsolatedFacetFiltering() async throws {
    let notesStore = LogNotesStore.inMemoryStore()
    let probe = SpyWorkbenchPortProbe()
    let unified = MockWorkbenchUnifiedLogStreamer()
    let base = Date(timeIntervalSince1970: 1_700_000_000)
    unified.recentByPID[901] = [
        UnifiedLogEntryPayload(timestamp: base, severity: .error, message: #"{"status":500}"#)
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
    try await waitUntil { store.displayedLogEntries.count == 1 }

    // Capture a live log note
    store.sendLogEntriesToNotes(entrySequenceOverride: store.displayedLogEntries[0].sequence)
    let logNote = try #require(store.logNotes.first)

    // Paste clipboard as note
    #expect(store.pasteClipboardAsNote(clipboardString: "   ") == nil)
    let pasted = try #require(store.pasteClipboardAsNote(clipboardString: "SELECT * FROM users WHERE id = 1"))
    #expect(pasted.origin == .scratchpad)

    // Edit scratchpad body -> re-parses structured SQL to JSON
    store.updateScratchpadNote(id: pasted.id, title: "Updated JSON", message: #"{"hello":"world"}"#)
    try await waitUntil { store.structuredLogNote(pasted.id)?.parsed.kind == .json }
    #expect(store.logNotes.last?.title == "Updated JSON")

    // Tag add/remove & collapse all
    store.addLogNoteTag(id: logNote.id, tag: "Bug")
    store.addLogNoteTag(id: logNote.id, tag: "bug")
    store.addLogNoteTag(id: pasted.id, tag: "After")
    #expect(store.logNotes[0].tags == ["Bug"])

    store.setAllLogNotesCollapsed(true)
    #expect(store.areAllLogNotesCollapsed == true)
    store.toggleLogNoteCollapsed(id: pasted.id)
    #expect(store.areAllLogNotesCollapsed == false)

    // Facet filtering does not affect live Logs filters
    store.logSearchQuery = "status"
    store.minimumLogSeverity = .default

    store.notesPayloadFilter = .scratchpad
    #expect(store.filteredLogNotes.map(\.id) == [pasted.id])

    store.notesPayloadFilter = .json
    #expect(store.filteredLogNotes.count == 2)

    store.notesSeverityFilter = .error
    #expect(store.filteredLogNotes.map(\.id) == [logNote.id])

    store.notesTagFilter = "Bug"
    #expect(store.filteredLogNotes.map(\.id) == [logNote.id])

    store.resetNotesFilters()
    #expect(store.filteredLogNotes.count == 2)
    #expect(store.hasActiveNotesFilters == false)
    #expect(store.logSearchQuery == "status")
    #expect(store.minimumLogSeverity == .default)
}

@MainActor
@Test func runtimeStoreNotesComparisonPruningAndTimingBaseline() async throws {
    let base = Date(timeIntervalSince1970: 1_700_000_000)
    let n1 = LogNoteEntry(entryTimestamp: base, source: .supervised, message: #"{"v":1,"k":"a"}"#)
    let n2 = LogNoteEntry(entryTimestamp: base.addingTimeInterval(0.042), source: .supervised, message: #"{"k":"b","v":1}"#)
    let n3 = LogNoteEntry(entryTimestamp: base.addingTimeInterval(0.100), source: .supervised, message: "scratch", origin: .scratchpad)

    let store = RuntimeStore(
        preferencesStore: InMemoryWorkbenchPrefsStore(),
        notesStore: LogNotesStore.inMemoryStore(initialNotes: [n1, n2, n3]),
        portProbe: SpyWorkbenchPortProbe(),
        processLogService: ProcessLogService(portProbe: SpyWorkbenchPortProbe())
    )

    // Timing deltas & baseline pinning
    let consecutive = store.noteTimings(for: store.logNotes)
    #expect(consecutive[n1.id] == nil)
    #expect(consecutive[n2.id]?.badgeText == "+42ms")
    #expect(consecutive[n3.id] == nil)

    store.toggleTimingBaseline(id: n2.id)
    let anchored = store.noteTimings(for: store.logNotes)
    #expect(anchored[n2.id]?.badgeText == "Baseline (0ms)")
    #expect(anchored[n1.id]?.badgeText == "-42ms")

    // Comparison & swap
    store.toggleCompareNote(id: n1.id)
    #expect(store.compareNoteIDs == [n1.id])
    #expect(store.activeNoteDiff == nil)

    store.toggleCompareNote(id: n2.id)
    try await waitUntil { store.activeNoteDiff != nil && !store.isComputingNoteDiff }
    #expect(store.activeNoteDiff?.leftNoteID == n1.id)
    #expect(store.activeNoteDiff?.rightNoteID == n2.id)
    #expect(store.activeNoteDiff?.changeCount == 1)

    store.swapComparedNotes()
    try await waitUntil { store.activeNoteDiff?.leftNoteID == n2.id && !store.isComputingNoteDiff }
    #expect(store.activeNoteDiff?.rightNoteID == n1.id)

    // Deleting compared & baseline note prunes comparison and clears baseline
    store.deleteLogNote(id: n2.id)
    #expect(store.compareNoteIDs == [n1.id])
    #expect(store.activeNoteDiff == nil)
    #expect(store.timingBaselineNoteID == nil)

    store.clearLogNotes()
    #expect(store.compareNoteIDs.isEmpty)
}

@MainActor
@Test func runtimeStoreContextCaptureJumpToLogAIExportAndIDEOpening() async throws {
    let probe = SpyWorkbenchPortProbe()
    probe.samples = [
        RawProcessSample(
            process: RawProcessInfo(pid: 700, ppid: 1, pgid: 700, uid: 501, name: "api-server", workingDirectory: "/repo/api"),
            cpuPercent: 1.0
        )
    ]
    let unified = MockWorkbenchUnifiedLogStreamer()
    let base = Date(timeIntervalSince1970: 1_700_000_000)
    unified.recentByPID[700] = (0..<12).map { idx in
        UnifiedLogEntryPayload(
            timestamp: base.addingTimeInterval(Double(idx)),
            severity: idx == 6 ? .error : .default,
            message: "line-\(idx)"
        )
    }
    let service = ProcessLogService(portProbe: probe, unifiedLogStreamer: unified, flushInterval: 0.005)
    let launcher = SpyWorkbenchToolLauncher()
    launcher.tools = [
        ExternalToolApp(name: "Cursor", bundleIdentifier: "com.todesktop.230313mzl4w4u92", appBundlePath: "/Applications/Cursor.app", kind: .ide),
        ExternalToolApp(name: "Ghostty", bundleIdentifier: "com.mitchellh.ghostty", appBundlePath: "/Applications/Ghostty.app", kind: .terminal)
    ]

    let store = RuntimeStore(
        preferencesStore: InMemoryWorkbenchPrefsStore(),
        notesStore: LogNotesStore.inMemoryStore(),
        portProbe: probe,
        processLogService: service,
        toolLauncher: launcher,
        currentUIDProvider: { 501 },
        dateProvider: { base }
    )
    store.processLogsOnly = false
    store.setConsoleWindowOpen(true)
    defer { store.setConsoleWindowOpen(false) }
    await store.refreshNow()
    store.openConsole(for: .hostProcess(pid: 700))
    try await waitUntil("displayedLogEntries.count == 12 (got \(store.displayedLogEntries.count))") { store.displayedLogEntries.count == 12 }

    let targetSeq = store.displayedLogEntries[6].sequence
    let edgeSeq = store.displayedLogEntries[1].sequence

    // Capture ±5 context without disturbing tab or tailing
    store.sendLogEntryWithContextToNotes(entrySequence: targetSeq, radius: 5)
    store.sendLogEntryWithContextToNotes(entrySequence: edgeSeq, radius: 5)
    #expect(store.consoleDetailTab == .logs)
    #expect(store.isLogTailPaused == false)
    #expect(store.logNotes.count == 2)

    let centerNote = store.logNotes[0]
    #expect(centerNote.contextLines.count == 11)
    #expect(centerNote.contextLines[5].isPrimary == true)
    #expect(centerNote.contextLines[5].message == "line-6")
    #expect(centerNote.workingDirectory == "/repo/api")

    let edgeNote = store.logNotes[1]
    #expect(edgeNote.contextLines.count == 7) // indices 0...6
    #expect(edgeNote.contextLines[1].isPrimary == true)

    // Jump to Log switches tab, pauses tailing, selects & requests scroll
    store.consoleDetailTab = .notes
    #expect(store.canJumpToLiveLog(centerNote) == true)
    store.jumpToLiveLog(for: centerNote)
    #expect(store.consoleDetailTab == .logs)
    #expect(store.isLogTailPaused == true)
    #expect(store.selectedLogEntryIDs == [targetSeq])
    #expect(store.searchScrollTargetSequence == targetSeq)
    #expect(store.searchScrollRequestToken == 1)

    // Markdown & AI Export
    var copiedMarkdown = ""
    store.copyNotesAsMarkdown(noteID: centerNote.id) { copiedMarkdown = $0 }
    #expect(copiedMarkdown.contains("line-6"))
    #expect(copiedMarkdown.contains("Surrounding Context (11 lines)"))

    let agent = InstalledAIAgentCLI(cli: .claude, executablePath: "/opt/homebrew/bin/claude")
    store.exportNotesToAI(agent: agent, noteID: centerNote.id, clipboardWriter: { _ in })
    #expect(store.aiExportStatusMessage?.contains("Claude Code") == true)
    #expect(launcher.openedWorkspaces.first?.dir == "/repo/api")

    // IDE file opening
    let loc = SourceFileLocationInsight(rawReference: "src/app.ts:42:9", resolvedPath: "/repo/api/src/app.ts", displayPath: "src/app.ts", line: 42, column: 9)
    store.openSourceLocationInIDE(loc)
    #expect(launcher.openedFiles.count == 1)
    #expect(launcher.openedFiles.first?.path == "/repo/api/src/app.ts")
    #expect(launcher.openedFiles.first?.line == 42)
    #expect(launcher.openedFiles.first?.column == 9)

    // Clearing logs disables Jump to Log
    let oldEpoch = store.logSession.clearEpoch
    store.clearConsoleLogs()
    try await waitUntil("clearEpoch != \(oldEpoch) (got \(store.logSession.clearEpoch))") { store.logSession.clearEpoch != oldEpoch }
    #expect(store.canJumpToLiveLog(centerNote) == false)
}
