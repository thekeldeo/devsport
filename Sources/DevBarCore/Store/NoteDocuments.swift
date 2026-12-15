import Foundation
import Observation

/// The v1 envelope remains the source of metadata, including legacy fields.
/// The editor owns live text. Read it only for saves, export and hand-off.
@MainActor @Observable
public final class NoteDocuments {
    public private(set) var entries: [LogNoteEntry]
    public private(set) var saveFailed = false
    public private(set) var hasText = false

    private let storage: any LogNotesPersisting
    private let writer = DispatchQueue(label: "devbar.notes.save", qos: .utility)
    @ObservationIgnored private var read: (() -> String)?
    @ObservationIgnored private var replace: ((String) -> Void)?
    @ObservationIgnored private var buffer: String
    private let blank = LogNoteEntry(entryTimestamp: Date(), source: .supervised, message: "", origin: .scratchpad)
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var savedRevision = 0

    public init(storage: any LogNotesPersisting) {
        self.storage = storage
        let loaded = storage.load()
        entries = loaded
        buffer = loaded.first?.sharedText ?? loaded.map(\.message).joined(separator: "\n\n")
        hasText = !buffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var text: String { read?() ?? buffer }

    public var snapshot: [LogNoteEntry] {
        var entry = entries.first ?? blank
        entry.message = text
        entry.sharedText = nil
        return entry.message.isEmpty ? [] : [entry]
    }

    private var persisted: [LogNoteEntry] {
        guard !entries.isEmpty else { return snapshot }
        var items = entries
        if items.count == 1 {
            items[0].message = text
        } else {
            items[0].sharedText = text
        }
        return items
    }

    public func attach(read: @escaping () -> String, replace: @escaping (String) -> Void) {
        self.read = read
        self.replace = replace
    }

    public func detach() {
        buffer = text
        read = nil
        replace = nil
    }

    public func append(_ message: String) {
        let current = text
        buffer = current.isEmpty ? message : current + "\n\n" + message
        replace?(buffer)
        changed()
    }

    public func clearAll() {
        entries = []
        buffer = ""
        hasText = false
        replace?("")
        revision += 1
        pending?.cancel()
        save()
    }

    public func changed() {
        hasText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        revision += 1
        schedule()
    }

    private func schedule() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            self.save()
        }
    }

    private func save() {
        let items = persisted
        let version = revision
        writer.async { [weak self, storage] in
            let success = (try? storage.save(items)) != nil
            Task { @MainActor in
                guard let self, version == self.revision, version > self.savedRevision else { return }
                self.saveFailed = !success
                if success { self.savedRevision = version }
            }
        }
    }

    /// Termination cannot await a Task. Drain older writes before the final snapshot.
    public func flush() {
        pending?.cancel()
        guard revision != savedRevision else { return }
        let items = persisted
        do {
            try writer.sync { try storage.save(items) }
            savedRevision = revision
            saveFailed = false
        } catch {
            saveFailed = true
        }
    }
}
