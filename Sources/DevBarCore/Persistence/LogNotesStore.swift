import Foundation

public struct PersistedLogNotesEnvelope: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var notes: [LogNoteEntry]

    public init(version: Int = PersistedLogNotesEnvelope.currentVersion, notes: [LogNoteEntry]) {
        self.version = version
        self.notes = notes
    }
}

public protocol LogNotesPersisting: Sendable {
    func load() -> [LogNoteEntry]
    func save(_ notes: [LogNoteEntry]) throws
}

public final class LogNotesStore: LogNotesPersisting, @unchecked Sendable {
    public enum Backing: Sendable {
        case jsonFile(URL)
        case inMemory
    }

    private let backing: Backing
    private let lock = NSLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var inMemoryNotes: [LogNoteEntry]

    public init(backing: Backing = .jsonFile(LogNotesStore.defaultFileURL()), initialNotes: [LogNoteEntry] = []) {
        self.backing = backing
        self.inMemoryNotes = initialNotes
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = encoder
        self.decoder = JSONDecoder()
    }

    public convenience init(jsonFileURL: URL) {
        self.init(backing: .jsonFile(jsonFileURL))
    }

    public static func defaultFileURL(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("DevBar", isDirectory: true)
            .appendingPathComponent("console-notes-v1.json", isDirectory: false)
    }

    public static func defaultFileStore() -> LogNotesStore {
        LogNotesStore(backing: .jsonFile(defaultFileURL()))
    }

    public static func inMemoryStore(initialNotes: [LogNoteEntry] = []) -> LogNotesStore {
        LogNotesStore(backing: .inMemory, initialNotes: initialNotes)
    }

    public func load() -> [LogNoteEntry] {
        lock.lock()
        defer { lock.unlock() }

        switch backing {
        case .inMemory:
            return inMemoryNotes

        case let .jsonFile(url):
            guard let data = try? Data(contentsOf: url),
                  let envelope = try? decoder.decode(PersistedLogNotesEnvelope.self, from: data),
                  envelope.version >= 1,
                  envelope.version <= PersistedLogNotesEnvelope.currentVersion else {
                return []
            }
            return envelope.notes
        }
    }

    public func save(_ notes: [LogNoteEntry]) throws {
        lock.lock()
        defer { lock.unlock() }

        switch backing {
        case .inMemory:
            inMemoryNotes = notes

        case let .jsonFile(url):
            let dir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let envelope = PersistedLogNotesEnvelope(
                version: PersistedLogNotesEnvelope.currentVersion,
                notes: notes
            )
            let data = try encoder.encode(envelope)
            try data.write(to: url, options: [.atomic])
        }
    }
}
