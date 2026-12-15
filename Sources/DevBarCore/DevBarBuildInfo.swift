import Foundation

public enum DevBarBuildInfo {
    public static let appName = "Porthole"
    public static let bundleIdentifier = "com.thekeldeo.devbar"
    public static let version = "0.1.2"

    /// Resolves the configured log viewport mode, preferring `PORTHOLE_LOG_VIEW`
    /// and falling back to the legacy `DEVBAR_LOG_VIEW` environment variable.
    public static func logViewMode(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        if let portholeMode = environment["PORTHOLE_LOG_VIEW"], !portholeMode.isEmpty {
            return portholeMode
        }
        if let devbarMode = environment["DEVBAR_LOG_VIEW"], !devbarMode.isEmpty {
            return devbarMode
        }
        return nil
    }
}
