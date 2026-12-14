import Foundation
import Testing
@testable import DevBarCore

@Test func logNotesStoreRoundTripsAndExcludesTransientSessionPointers() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-notes-store-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let fileURL = tempDir.appendingPathComponent("nested/console-notes-v1.json")
    let store = LogNotesStore(jsonFileURL: fileURL)

    let ts = Date(timeIntervalSince1970: 1_700_000_123.456)
    let logNote = LogNoteEntry(
        capturedAt: ts.addingTimeInterval(2),
        entryTimestamp: ts,
        source: .docker,
        severity: .error,
        subsystem: "api.db",
        category: "query",
        message: "{\"sql\":\"SELECT * FROM users WHERE id = $1\",\"params\":[42]}",
        targetID: "container:c1",
        serviceLabel: "app/api",
        serviceColorIndex: 1,
        annotation: "Slow query on login",
        expandNestedJSON: false,
        origin: .logEntry,
        title: "Login query",
        tags: ["Bug", "Slow", "bug"],
        isCollapsed: true,
        contextLines: [
            LogNoteContextLine(
                formattedTimestamp: "12:00:00.000",
                serviceLabel: "app/api",
                source: .docker,
                severity: .info,
                message: "starting request",
                isPrimary: false
            ),
            LogNoteContextLine(
                formattedTimestamp: "12:00:00.123",
                serviceLabel: "app/api",
                source: .docker,
                severity: .error,
                message: "{\"sql\":\"SELECT * FROM users WHERE id = $1\",\"params\":[42]}",
                isPrimary: true
            )
        ],
        workingDirectory: "/Users/dev/project",
        sourceSessionID: UUID(),
        sourceClearEpoch: 7,
        sourceSequence: 99
    )

    let scratchpad = LogNoteEntry(
        entryTimestamp: ts.addingTimeInterval(5),
        source: .supervised,
        severity: .default,
        message: "SELECT 1",
        annotation: "Hypothesis",
        origin: .scratchpad,
        title: "Check DB"
    )

    try store.save([logNote, scratchpad])
    #expect(FileManager.default.fileExists(atPath: fileURL.path))

    let reloaded = LogNotesStore(jsonFileURL: fileURL).load()
    #expect(reloaded.count == 2)

    let restoredLog = reloaded[0]
    #expect(restoredLog.id == logNote.id)
    #expect(restoredLog.entryTimestamp == ts)
    #expect(restoredLog.serviceLabel == "app/api")
    #expect(restoredLog.annotation == "Slow query on login")
    #expect(restoredLog.expandNestedJSON == false)
    #expect(restoredLog.origin == .logEntry)
    #expect(restoredLog.title == "Login query")
    #expect(restoredLog.tags == ["Bug", "Slow"])
    #expect(restoredLog.isCollapsed == true)
    #expect(restoredLog.contextLines.count == 2)
    #expect(restoredLog.contextLines[1].isPrimary == true)
    #expect(restoredLog.workingDirectory == "/Users/dev/project")

    // Transient session pointers must not be persisted
    #expect(restoredLog.sourceSessionID == nil)
    #expect(restoredLog.sourceClearEpoch == 0)
    #expect(restoredLog.sourceSequence == nil)

    let restoredScratch = reloaded[1]
    #expect(restoredScratch.origin == .scratchpad)
    #expect(restoredScratch.title == "Check DB")
}

@Test func logNotesStoreHandlesMissingAndCorruptFilesAndAtomicOverwrite() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-notes-store-recovery-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let fileURL = tempDir.appendingPathComponent("console-notes-v1.json")
    let store = LogNotesStore(jsonFileURL: fileURL)

    // Missing file returns empty list cleanly
    #expect(store.load().isEmpty)

    // Corrupt JSON returns empty list cleanly
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    try Data("{not valid json".utf8).write(to: fileURL)
    #expect(store.load().isEmpty)

    // Unsupported future version returns empty list cleanly
    try Data("{\"version\":999,\"notes\":[]}".utf8).write(to: fileURL)
    #expect(store.load().isEmpty)

    // Atomic overwrite replaces corrupt file and subsequent saves overwrite cleanly
    let first = LogNoteEntry(entryTimestamp: Date(), source: .supervised, message: "first")
    try store.save([first])
    #expect(store.load().map(\.message) == ["first"])

    let second = LogNoteEntry(entryTimestamp: Date(), source: .supervised, message: "second")
    try store.save([second])
    #expect(store.load().map(\.message) == ["second"])

    // In-memory store backing
    let memStore = LogNotesStore.inMemoryStore(initialNotes: [first])
    #expect(memStore.load().map(\.message) == ["first"])
    try memStore.save([])
    #expect(memStore.load().isEmpty)
}

@MainActor
@Test func noteDocumentsUpgradeAndRollbackPreserveMetadata() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let legacy = LogNotesStore(jsonFileURL: dir.appendingPathComponent("v1.json"))
    let line = LogNoteContextLine(formattedTimestamp: "12:00", serviceLabel: "api", source: .docker,
                                  severity: .error, message: "problem", isPrimary: true)
    let first = LogNoteEntry(entryTimestamp: Date(), source: .docker, message: "capture", annotation: "keep",
                             title: "title", tags: ["review"], contextLines: [line])
    let second = LogNoteEntry(entryTimestamp: Date(), source: .supervised, message: "scratch", origin: .scratchpad)
    try legacy.save([first, second])
    let copy = dir.appendingPathComponent("copy.json")
    try FileManager.default.copyItem(at: dir.appendingPathComponent("v1.json"), to: copy)
    let adapter = LogNotesStore(jsonFileURL: copy)
    let documents = NoteDocuments(storage: adapter)
    let expected = adapter.load()
    #expect(documents.entries == expected)
    #expect(documents.text == "capture\n\nscratch")
    documents.attach(read: { "edited 🙂" }, replace: { _ in })
    documents.changed()
    documents.detach()
    documents.append("new")
    documents.flush()
    let reopened = NoteDocuments(storage: adapter)
    #expect(reopened.text == "edited 🙂\n\nnew")
    #expect(reopened.snapshot.count == 1)
    var rollback = LogNotesStore(jsonFileURL: copy).load()
    rollback[0].sharedText = nil
    #expect(rollback == expected)
    reopened.clearAll()
    reopened.flush()
    #expect(adapter.load().isEmpty)
    #expect(NoteDocuments(storage: adapter).text.isEmpty)
    #expect(legacy.load().first?.message == "capture")
}

private final class DelayedNotesStorage: LogNotesPersisting, @unchecked Sendable {
    private let lock = NSLock()
    private var writes = 0
    private var data = [LogNoteEntry]()
    var attempts: Int { lock.withLock { writes } }
    func load() -> [LogNoteEntry] { lock.withLock { data } }
    func save(_ notes: [LogNoteEntry]) throws {
        let attempt = lock.withLock { writes += 1; return writes }
        if attempt == 1 { throw CocoaError(.fileWriteUnknown) }
        if attempt == 2 { Thread.sleep(forTimeInterval: 0.15) }
        lock.withLock { data = notes }
    }
}

@MainActor
@Test func noteDocumentsRetryAndDrainStaleWrites() async throws {
    let storage = DelayedNotesStorage()
    let documents = NoteDocuments(storage: storage)
    documents.append("first")
    documents.flush()
    #expect(documents.saveFailed)
    documents.append("retry")
    for _ in 0..<100 where storage.attempts < 2 {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(storage.attempts == 2)
    documents.append("latest")
    documents.flush()
    #expect(!documents.saveFailed)
    #expect(storage.load().first?.message == "first\n\nretry\n\nlatest")
    #expect(storage.attempts == 3)
}
