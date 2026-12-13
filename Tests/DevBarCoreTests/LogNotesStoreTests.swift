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
