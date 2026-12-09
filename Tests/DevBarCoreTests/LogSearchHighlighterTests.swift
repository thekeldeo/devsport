import Foundation
import SwiftUI
import Testing
@testable import DevBarCore

@Test func searchHighlighterComputesCaseInsensitiveMatchRangesAndHighlightsActiveMatch() {
    let text = "Error: timeout talking to TIMEOUT service"
    let ranges = LogSearchHighlighter.matchRanges(in: text, query: "timeout")
    #expect(ranges.count == 2)
    #expect(String(text[ranges[0]]) == "timeout")
    #expect(String(text[ranges[1]]) == "TIMEOUT")

    let matchBg = Color.yellow
    let activeBg = Color.orange
    let highlighted = LogSearchHighlighter.highlightedString(
        text,
        query: "timeout",
        activeMatchIndex: 1,
        matchBackground: matchBg,
        activeBackground: activeBg
    )

    let highlightedRuns = highlighted.runs.filter { $0.backgroundColor != nil }
    #expect(highlightedRuns.count == 2)
    #expect(String(highlighted[highlightedRuns[0].range].characters) == "timeout")
    #expect(highlightedRuns[0].backgroundColor == matchBg)
    #expect(String(highlighted[highlightedRuns[1].range].characters) == "TIMEOUT")
    #expect(highlightedRuns[1].backgroundColor == activeBg)
}

@Test func searchHighlighterIndexesEntriesAndExpandedBlocksForPrevNextNavigation() {
    let entries = [
        LogEntry(sequence: 10, source: .supervised, message: "first match here"),
        LogEntry(sequence: 11, source: .supervised, message: "no hit on this row"),
        LogEntry(sequence: 12, source: .supervised, message: "second MATCH and third match")
    ]
    let expanded = [
        UInt64(11): "{\n  \"note\": \"expanded match\"\n}"
    ]

    let index = LogSearchHighlighter.buildMatchIndex(
        entries: entries,
        query: "match",
        expandedStructuredPayloads: expanded
    )

    #expect(index.totalCount == 4)
    #expect(index.activeLocation(at: 0) == LogSearchMatchLocation(entrySequence: 10, isStructuredBlock: false, matchIndexInSegment: 0))
    #expect(index.activeLocation(at: 1) == LogSearchMatchLocation(entrySequence: 11, isStructuredBlock: true, matchIndexInSegment: 0))
    #expect(index.activeLocation(at: 2) == LogSearchMatchLocation(entrySequence: 12, isStructuredBlock: false, matchIndexInSegment: 0))
    #expect(index.activeLocation(at: 3) == LogSearchMatchLocation(entrySequence: 12, isStructuredBlock: false, matchIndexInSegment: 1))

    #expect(index.wrappedIndex(from: 0, delta: -1) == 3)
    #expect(index.wrappedIndex(from: 3, delta: 1) == 0)
    #expect(index.activeMatchIndexInSegment(for: 12, isStructuredBlock: false, activeIndex: 3) == 1)
    #expect(index.activeMatchIndexInSegment(for: 11, isStructuredBlock: true, activeIndex: 1) == 0)
}

@Test func searchHighlighterOverlaysHighlightsOnStructuredTokens() {
    let tokens = [
        StructuredToken(text: "\"query\"", kind: .key),
        StructuredToken(text: ": ", kind: .punctuation),
        StructuredToken(text: "\"SELECT * FROM users\"", kind: .string)
    ]

    let matchBg = Color.yellow
    let activeBg = Color.orange
    let attr = LogSearchHighlighter.highlightedStructuredString(
        tokens: tokens,
        query: "users",
        activeMatchIndex: 0,
        colorForToken: { kind in
            kind == .key ? .blue : .green
        },
        matchBackground: matchBg,
        activeBackground: activeBg
    )

    let activeRuns = attr.runs.filter { $0.backgroundColor == activeBg }
    #expect(activeRuns.count == 1)
    #expect(String(attr[activeRuns[0].range].characters) == "users")
}
