import Foundation

/// A character-level endpoint inside a virtualized log stream, identified by row sequence and UTF-16 offset.
public struct LogTextPoint: Equatable, Comparable, Sendable {
    public var sequence: UInt64
    public var charOffset: Int

    public init(sequence: UInt64, charOffset: Int) {
        self.sequence = sequence
        self.charOffset = max(0, charOffset)
    }

    public static func < (lhs: LogTextPoint, rhs: LogTextPoint) -> Bool {
        if lhs.sequence != rhs.sequence {
            return lhs.sequence < rhs.sequence
        }
        return lhs.charOffset < rhs.charOffset
    }
}

/// Cross-line drag text selection span between an anchor point and a head point.
public struct LogTextSelection: Equatable, Sendable {
    public var anchor: LogTextPoint
    public var head: LogTextPoint

    public init(anchor: LogTextPoint, head: LogTextPoint) {
        self.anchor = anchor
        self.head = head
    }

    /// Endpoints ordered chronologically by `(sequence, charOffset)`.
    public var normalized: (start: LogTextPoint, end: LogTextPoint) {
        anchor <= head ? (anchor, head) : (head, anchor)
    }

    public var isEmpty: Bool {
        anchor == head
    }

    /// Returns the selected UTF-16 character range for `sequence` within text of `textLength` UTF-16 code units.
    public func characterRange(forSequence sequence: UInt64, textLength: Int) -> NSRange? {
        guard !isEmpty, textLength > 0 else { return nil }
        let (start, end) = normalized
        guard sequence >= start.sequence && sequence <= end.sequence else {
            return nil
        }
        let lower: Int
        let upper: Int
        if start.sequence == end.sequence {
            lower = min(textLength, max(0, start.charOffset))
            upper = min(textLength, max(0, end.charOffset))
        } else if sequence == start.sequence {
            lower = min(textLength, max(0, start.charOffset))
            upper = textLength
        } else if sequence == end.sequence {
            lower = 0
            upper = min(textLength, max(0, end.charOffset))
        } else {
            lower = 0
            upper = textLength
        }
        guard upper > lower else { return nil }
        return NSRange(location: lower, length: upper - lower)
    }

    /// Extracts selected text across chronologically ordered `entries`, joining rows with `"\n"`.
    public func extractText<S: Sequence>(
        from entries: S,
        textForEntry: (LogEntry) -> String = { $0.message }
    ) -> String where S.Element == LogEntry {
        guard !isEmpty else { return "" }
        let (start, end) = normalized
        var lines: [String] = []
        for entry in entries {
            if entry.sequence < start.sequence { continue }
            if entry.sequence > end.sequence { break }
            let text = textForEntry(entry)
            let nsText = text as NSString
            let length = nsText.length
            if start.sequence == end.sequence {
                let lo = min(length, max(0, start.charOffset))
                let hi = min(length, max(0, end.charOffset))
                if hi > lo {
                    lines.append(nsText.substring(with: NSRange(location: lo, length: hi - lo)))
                }
            } else if entry.sequence == start.sequence {
                let lo = min(length, max(0, start.charOffset))
                lines.append(nsText.substring(from: lo))
            } else if entry.sequence == end.sequence {
                let hi = min(length, max(0, end.charOffset))
                lines.append(nsText.substring(to: hi))
            } else {
                lines.append(text)
            }
        }
        return lines.joined(separator: "\n")
    }
}
