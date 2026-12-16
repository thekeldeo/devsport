import Foundation

public enum DevBarBuildInfo {
    public static let appName = "Devsport"
    public static let bundleIdentifier = "com.thekeldeo.devbar"
    public static let version = "0.3.1"

    /// Resolves the configured log viewport mode, preferring `DEVSPORT_LOG_VIEW`,
    /// then `PORTHOLE_LOG_VIEW`, and falling back to `DEVBAR_LOG_VIEW`.
    public static func logViewMode(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        for key in ["DEVSPORT_LOG_VIEW", "PORTHOLE_LOG_VIEW", "DEVBAR_LOG_VIEW"] {
            if let mode = environment[key], !mode.isEmpty {
                return mode
            }
        }
        return nil
    }
}
