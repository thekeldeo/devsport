import Foundation

public enum LogCopyPreset: Sendable {
    case selected, visible, errors, last(Int), raw
}

/// Frozen at the click, before any asynchronous formatting starts.
public struct LogCopy: Sendable {
    let rows: [LogEntry]
    let selected: Set<UInt64>
    let includeService: Bool

    public func format(_ preset: LogCopyPreset) -> String {
        let entries: [LogEntry]
        switch preset {
        case .selected: entries = rows.filter { selected.contains($0.sequence) }
        case .visible: entries = rows
        case .errors: entries = rows.filter { $0.severity >= .error }
        case let .last(count): entries = Array(rows.suffix(max(0, count)))
        case .raw: return rows.map(\.message).joined(separator: "\n")
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return entries.map { entry in
            let ts = formatter.string(from: entry.timestamp)
            let svc = (includeService ? entry.serviceLabel.map { " [\($0)]" } : nil) ?? ""
            return "[\(ts)]\(svc) [\(entry.source.shortBadgeLabel)] [\(entry.severity.displayName)] \(entry.message)"
        }.joined(separator: "\n")
    }
}
