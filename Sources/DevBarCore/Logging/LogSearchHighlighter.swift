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
    struct Row: Equatable, Sendable {
        let id: UInt64
        let message: Int
        var expanded: Int
        var count: Int { message + expanded }
    }
    struct Page: Equatable, Sendable {
        var rows = [Row]()
        var count = 0
        var end = 0
    }
    private var explicit: [LogSearchMatchLocation]?
    private var pages = [Page]()
    public var matches: [LogSearchMatchLocation] {
        if let explicit { return explicit }
        return pages.flatMap { page in
            page.rows.flatMap { row in
                (0..<row.count).map { Self.location(row, $0) }
            }
        }
    }

    public init(matches: [LogSearchMatchLocation] = []) {
        explicit = matches.isEmpty ? nil : matches
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.matches == rhs.matches }

    public var totalCount: Int { explicit?.count ?? pages.last?.end ?? 0 }

    mutating func append(_ row: Row) {
        if pages.last?.rows.last?.id.quotientAndRemainder(dividingBy: 128).quotient != row.id / 128 {
            pages.append(Page(end: totalCount))
        }
        let last = pages.count - 1
        pages[last].rows.append(row)
        pages[last].count += row.count
        pages[last].end += row.count
    }

    mutating func roll(first: UInt64, changed: Set<UInt64>, expandedCounts: [UInt64: Int]) {
        let drop = pages.prefix { ($0.rows.last?.id ?? 0) < first }.count
        if drop > 0 { pages.removeFirst(drop) }
        if let id = pages.first?.rows.first?.id, id < first {
            pages[0].rows.removeAll { $0.id < first }
            pages[0].count = pages[0].rows.reduce(0) { $0 + $1.count }
        }
        for id in changed {
            guard let i = pages.firstIndex(where: { $0.rows.last!.id >= id }),
                  let j = pages[i].rows.firstIndex(where: { $0.id == id }) else { continue }
            let replacement = expandedCounts[id] ?? 0
            let delta = replacement - pages[i].rows[j].expanded
            pages[i].rows[j].expanded = replacement
            pages[i].count += delta
        }
        var end = 0
        for i in pages.indices {
            end += pages[i].count
            pages[i].end = end
        }
    }

    private static func location(_ row: Row, _ offset: Int) -> LogSearchMatchLocation {
        let expanded = offset >= row.message
        return LogSearchMatchLocation(entrySequence: row.id, isStructuredBlock: expanded,
                                      matchIndexInSegment: expanded ? offset - row.message : offset)
    }

    public func activeLocation(at activeIndex: Int) -> LogSearchMatchLocation? {
        guard totalCount > 0 else { return nil }
        let rank = wrappedIndex(from: activeIndex, delta: 0)
        if let explicit { return explicit[rank] }
        var lo = 0, hi = pages.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if pages[mid].end <= rank { lo = mid + 1 } else { hi = mid }
        }
        let page = pages[lo]
        var offset = rank - (page.end - page.count)
        for row in page.rows {
            if offset < row.count { return Self.location(row, offset) }
            offset -= row.count
        }
        return nil
    }

    public func wrappedIndex(from currentIndex: Int, delta: Int) -> Int {
        guard totalCount > 0 else { return 0 }
        return ((currentIndex + delta) % totalCount + totalCount) % totalCount
    }

    func rank(atOrAfter target: LogSearchMatchLocation) -> Int {
        var low = 0, high = totalCount
        let key = (target.entrySequence, target.isStructuredBlock ? 1 : 0, target.matchIndexInSegment)
        while low < high {
            let middle = (low + high) / 2
            guard let item = activeLocation(at: middle) else { break }
            if (item.entrySequence, item.isStructuredBlock ? 1 : 0, item.matchIndexInSegment) < key {
                low = middle + 1
            } else { high = middle }
        }
        return low == totalCount ? 0 : low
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
        let source = text as NSString
        var cursor = 0
        while cursor < source.length {
            let found = source.range(of: trimmed, options: .caseInsensitive,
                                     range: NSRange(location: cursor, length: source.length - cursor))
            if found.location == NSNotFound { return ranges }
            guard found.length > 0, let range = Range(found, in: text) else { break }
            ranges.append(range)
            cursor = NSMaxRange(found)
        }
        if cursor == source.length { return ranges }
        // A UTF-16 match can split a grapheme. Retain Swift's boundary handling in that case.
        ranges.removeAll(keepingCapacity: true)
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
