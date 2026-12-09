import Foundation
import SwiftUI

public struct LogSearchMatchLocation: Equatable, Hashable, Sendable {
    public let entrySequence: UInt64
    public let isStructuredBlock: Bool
    public let matchIndexInSegment: Int

    public init(
        entrySequence: UInt64,
        isStructuredBlock: Bool = false,
        matchIndexInSegment: Int
    ) {
        self.entrySequence = entrySequence
        self.isStructuredBlock = isStructuredBlock
        self.matchIndexInSegment = matchIndexInSegment
    }
}

public struct LogSearchIndex: Equatable, Sendable {
    public let matches: [LogSearchMatchLocation]

    public init(matches: [LogSearchMatchLocation] = []) {
        self.matches = matches
    }

    public var totalCount: Int {
        matches.count
    }

    public func activeLocation(at activeIndex: Int) -> LogSearchMatchLocation? {
        guard !matches.isEmpty else { return nil }
        let clamped = ((activeIndex % matches.count) + matches.count) % matches.count
        return matches[clamped]
    }

    public func wrappedIndex(from currentIndex: Int, delta: Int) -> Int {
        guard !matches.isEmpty else { return 0 }
        return ((currentIndex + delta) % matches.count + matches.count) % matches.count
    }

    public func activeMatchIndexInSegment(
        for entrySequence: UInt64,
        isStructuredBlock: Bool = false,
        activeIndex: Int
    ) -> Int? {
        guard let active = activeLocation(at: activeIndex),
              active.entrySequence == entrySequence,
              active.isStructuredBlock == isStructuredBlock else {
            return nil
        }
        return active.matchIndexInSegment
    }
}

public enum LogSearchHighlighter {
    public static let defaultMatchBackground = Color.yellow.opacity(0.32)
    public static let defaultActiveBackground = Color.orange.opacity(0.62)

    public static func matchRanges(in text: String, query: String) -> [Range<String.Index>] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !text.isEmpty else { return [] }

        var ranges: [Range<String.Index>] = []
        var searchStart = text.startIndex

        while searchStart < text.endIndex,
              let found = text.range(
                  of: trimmed,
                  options: [.caseInsensitive],
                  range: searchStart..<text.endIndex
              ) {
            ranges.append(found)
            if found.upperBound == found.lowerBound {
                searchStart = text.index(after: found.upperBound)
            } else {
                searchStart = found.upperBound
            }
        }

        return ranges
    }

    public static func buildMatchIndex(
        entries: [LogEntry],
        query: String,
        expandedStructuredPayloads: [UInt64: String] = [:]
    ) -> LogSearchIndex {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return LogSearchIndex() }

        var locations: [LogSearchMatchLocation] = []
        for entry in entries {
            let messageMatches = matchRanges(in: entry.message, query: trimmed)
            for idx in messageMatches.indices {
                locations.append(
                    LogSearchMatchLocation(
                        entrySequence: entry.sequence,
                        isStructuredBlock: false,
                        matchIndexInSegment: idx
                    )
                )
            }

            if let expandedText = expandedStructuredPayloads[entry.sequence] {
                let structuredMatches = matchRanges(in: expandedText, query: trimmed)
                for idx in structuredMatches.indices {
                    locations.append(
                        LogSearchMatchLocation(
                            entrySequence: entry.sequence,
                            isStructuredBlock: true,
                            matchIndexInSegment: idx
                        )
                    )
                }
            }
        }
        return LogSearchIndex(matches: locations)
    }

    public static func highlightedString(
        _ text: String,
        query: String,
        activeMatchIndex: Int? = nil,
        baseForeground: Color? = nil,
        matchBackground: Color = defaultMatchBackground,
        matchForeground: Color? = nil,
        activeBackground: Color = defaultActiveBackground,
        activeForeground: Color? = nil
    ) -> AttributedString {
        var attributed = AttributedString(text)
        if let baseForeground {
            attributed.foregroundColor = baseForeground
        }

        applyHighlights(
            to: &attributed,
            sourceText: text,
            query: query,
            activeMatchIndex: activeMatchIndex,
            matchBackground: matchBackground,
            matchForeground: matchForeground,
            activeBackground: activeBackground,
            activeForeground: activeForeground
        )
        return attributed
    }

    public static func highlightedStructuredString(
        tokens: [StructuredToken],
        query: String,
        activeMatchIndex: Int? = nil,
        colorForToken: (StructuredTokenKind) -> Color,
        matchBackground: Color = defaultMatchBackground,
        matchForeground: Color? = nil,
        activeBackground: Color = defaultActiveBackground,
        activeForeground: Color? = nil
    ) -> AttributedString {
        var attributed = AttributedString()
        var plainText = ""
        plainText.reserveCapacity(tokens.reduce(0) { $0 + $1.text.count })

        for token in tokens {
            var segment = AttributedString(token.text)
            segment.foregroundColor = colorForToken(token.kind)
            attributed.append(segment)
            plainText.append(token.text)
        }

        applyHighlights(
            to: &attributed,
            sourceText: plainText,
            query: query,
            activeMatchIndex: activeMatchIndex,
            matchBackground: matchBackground,
            matchForeground: matchForeground,
            activeBackground: activeBackground,
            activeForeground: activeForeground
        )
        return attributed
    }

    private static func applyHighlights(
        to attributed: inout AttributedString,
        sourceText: String,
        query: String,
        activeMatchIndex: Int?,
        matchBackground: Color,
        matchForeground: Color?,
        activeBackground: Color,
        activeForeground: Color?
    ) {
        let ranges = matchRanges(in: sourceText, query: query)
        guard !ranges.isEmpty else { return }

        for (idx, stringRange) in ranges.enumerated() {
            guard let lower = AttributedString.Index(stringRange.lowerBound, within: attributed),
                  let upper = AttributedString.Index(stringRange.upperBound, within: attributed) else {
                continue
            }
            let attrRange = lower..<upper
            let isActive = activeMatchIndex == idx
            attributed[attrRange].backgroundColor = isActive ? activeBackground : matchBackground
            if isActive, let activeForeground {
                attributed[attrRange].foregroundColor = activeForeground
            } else if !isActive, let matchForeground {
                attributed[attrRange].foregroundColor = matchForeground
            }
        }
    }
}
