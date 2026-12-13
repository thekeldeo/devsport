import Foundation

public struct LogNoteTimingInfo: Equatable, Hashable, Sendable {
    public var badgeText: String
    public var deltaSeconds: TimeInterval
    public var isBaseline: Bool

    public init(badgeText: String, deltaSeconds: TimeInterval, isBaseline: Bool) {
        self.badgeText = badgeText
        self.deltaSeconds = deltaSeconds
        self.isBaseline = isBaseline
    }
}

public enum LogNoteTimingFormatter {
    public static func computeTimings(
        for notes: [LogNoteEntry],
        baselineNoteID: UUID?,
        allNotes: [LogNoteEntry]? = nil
    ) -> [UUID: LogNoteTimingInfo] {
        let baselineNote: LogNoteEntry? = baselineNoteID.flatMap { targetID in
            notes.first(where: { $0.id == targetID })
                ?? allNotes?.first(where: { $0.id == targetID })
        }

        var result: [UUID: LogNoteTimingInfo] = [:]
        if let baselineNote {
            for note in notes {
                if note.id == baselineNote.id {
                    result[note.id] = LogNoteTimingInfo(
                        badgeText: "Baseline (0ms)",
                        deltaSeconds: 0,
                        isBaseline: true
                    )
                } else if note.origin == .logEntry {
                    let delta = note.entryTimestamp.timeIntervalSince(baselineNote.entryTimestamp)
                    result[note.id] = LogNoteTimingInfo(
                        badgeText: formatDelta(delta),
                        deltaSeconds: delta,
                        isBaseline: false
                    )
                }
            }
            return result
        }

        var previousLogNote: LogNoteEntry?
        for note in notes {
            guard note.origin == .logEntry else { continue }
            if let prev = previousLogNote {
                let delta = note.entryTimestamp.timeIntervalSince(prev.entryTimestamp)
                result[note.id] = LogNoteTimingInfo(
                    badgeText: formatDelta(delta),
                    deltaSeconds: delta,
                    isBaseline: false
                )
            }
            previousLogNote = note
        }
        return result
    }

    public static func formatDelta(_ deltaSeconds: TimeInterval) -> String {
        let totalMilliseconds = Int64((deltaSeconds * 1000.0).rounded())
        if totalMilliseconds == 0 {
            return "0ms"
        }
        let sign = totalMilliseconds > 0 ? "+" : "-"
        let absMs = abs(totalMilliseconds)

        if absMs < 1_000 {
            return "\(sign)\(absMs)ms"
        }

        if absMs < 60_000 {
            let formatted = String(format: "%.2f", Double(absMs) / 1000.0)
            let trimmed = trimTrailingDecimalZeros(formatted)
            return "\(sign)\(trimmed)s"
        }

        let totalSeconds = absMs / 1_000
        if totalSeconds < 3_600 {
            let minutes = totalSeconds / 60
            let seconds = totalSeconds % 60
            return seconds == 0 ? "\(sign)\(minutes)m" : "\(sign)\(minutes)m \(seconds)s"
        }

        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        return minutes == 0 ? "\(sign)\(hours)h" : "\(sign)\(hours)h \(minutes)m"
    }

    private static func trimTrailingDecimalZeros(_ text: String) -> String {
        guard text.contains(".") else { return text }
        var out = text
        while out.last == "0" {
            out.removeLast()
        }
        if out.last == "." {
            out.removeLast()
        }
        return out
    }
}
