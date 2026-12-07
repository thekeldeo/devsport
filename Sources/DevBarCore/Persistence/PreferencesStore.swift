import Foundation

public protocol PreferencesPersisting: Sendable {
    func load() -> AppPreferences
    func save(_ preferences: AppPreferences) throws
}

public final class PreferencesStore: PreferencesPersisting, @unchecked Sendable {
    public enum Backing {
        case userDefaults(UserDefaults, key: String)
        case jsonFile(URL)
    }

    public static let defaultUserDefaultsKey = "com.thekeldeo.devbar.preferences.v1"

    private let backing: Backing
    private let lock = NSLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(backing: Backing = .userDefaults(.standard, key: PreferencesStore.defaultUserDefaultsKey)) {
        self.backing = backing
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = encoder
        self.decoder = JSONDecoder()
    }

    public convenience init(jsonFileURL: URL) {
        self.init(backing: .jsonFile(jsonFileURL))
    }

    public convenience init(userDefaults: UserDefaults, key: String = PreferencesStore.defaultUserDefaultsKey) {
        self.init(backing: .userDefaults(userDefaults, key: key))
    }

    public func load() -> AppPreferences {
        lock.lock()
        defer { lock.unlock() }

        switch backing {
        case let .userDefaults(defaults, key):
            guard let data = defaults.data(forKey: key),
                  let decoded = try? decoder.decode(AppPreferences.self, from: data)
            else {
                return AppPreferences()
            }
            return decoded

        case let .jsonFile(url):
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? decoder.decode(AppPreferences.self, from: data)
            else {
                return AppPreferences()
            }
            return decoded
        }
    }

    public func save(_ preferences: AppPreferences) throws {
        lock.lock()
        defer { lock.unlock() }

        let data = try encoder.encode(preferences)
        switch backing {
        case let .userDefaults(defaults, key):
            defaults.set(data, forKey: key)

        case let .jsonFile(url):
            let dir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic])
        }
    }
}
