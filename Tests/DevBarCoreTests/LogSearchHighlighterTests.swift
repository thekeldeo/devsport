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

@MainActor
@Test func projectionChangeWithSameEndpointsInvalidatesOccurrenceCache() {
    let cache = RuntimeStoreSearchIndexCache()
    func resolve(_ id: UInt64, expanded: Bool) -> LogSearchIndex {
        cache.resolve(
            projection: .init(request: nil, sources: [], muted: [String(5-id)], filter: .all,
                              severity: .debug, processOnly: true, mode: .find),
            entries: [1, id, 4].map { LogEntry(sequence: $0, timestamp: Date(), source: .supervised, message: "match") },
            query: "match", expandedIDs: expanded ? [id] : [], expandedModes: [:],
            payloadProvider: { [id: "match"] }
        )
    }
    #expect(resolve(2, expanded: false).matches[1].entrySequence == 2)
    #expect(resolve(3, expanded: false).matches[1].entrySequence == 3)
    let expanded = resolve(3, expanded: true)
    #expect(expanded.totalCount == 4)
    #expect(expanded.matches[2].isStructuredBlock)
    #expect(resolve(3, expanded: true) == expanded)
    #expect(cache.buildCount == 3)
}

@MainActor
@Test func rollingOccurrencePagesMatchFullUnicodeScanAndOnlyInspectNewMessages() {
    let cache = RuntimeStoreSearchIndexCache()
    let projection = RuntimeStoreSearchIndexCache.Projection(request: UUID(), sources: [.supervised],
        muted: [], filter: .all, severity: .debug, processOnly: true, mode: .find)
    var entries: [LogEntry] = []
    var state = UInt64(19)
    for id in 1...650 {
        state = state &* 6364136223846793005 &+ 1
        entries.append(LogEntry(sequence: UInt64(id), source: .supervised,
                                message: ["αΓ", "γΓ", "ΓΓΓ", "other"][Int(state % 4)]))
        if entries.count > 275 { entries.removeFirst() }
        if !id.isMultiple(of: 13) { continue }
        let payload: [UInt64: String] = [entries[3].sequence: "Γγ"]
        let result = cache.resolve(projection: projection, entries: entries, query: "γ",
            expandedIDs: Set(payload.keys), expandedModes: [:], payloadProvider: { payload })
        let reference = LogSearchHighlighter.buildMatchIndex(entries: entries, query: "γ",
                                                             expandedStructuredPayloads: payload)
        #expect(result.matches == reference.matches)
        #expect(result.activeLocation(at: -1) == reference.matches.last)
        #expect(result.activeLocation(at: 201) == reference.activeLocation(at: 201))
        #expect(cache.inspected == id)
    }
}

@Test func rollingFiltersMatchReferenceAcrossMetadataMuteAndUnicodeChanges() {
    let cache = RuntimeStoreFilteredLogCache()
    var rows = [LogEntry]()
    var state = UInt64(23)
    for id in 1...700 {
        state = state &* 2862933555777941757 &+ 3037000493
        let code = state >> 32
        rows.append(LogEntry(sequence: UInt64(id), source: .supervised,
                             severity: code.isMultiple(of: 3) ? .error : .info,
                             category: code.isMultiple(of: 5) ? "Γ" : nil,
                             message: code.isMultiple(of: 7) ? "γ" : "other",
                             targetID: code.isMultiple(of: 2) ? "a" : "b"))
        if rows.count > 270 { rows.removeFirst() }
        guard id.isMultiple(of: 10) else { continue }
        let muted: Set<String> = (id / 100).isMultiple(of: 2) ? ["a"] : ["b"]
        let severity: LogSeverity = (id / 70).isMultiple(of: 2) ? .debug : .error
        let actual = cache.resolve(entries: rows, logSearchQuery: "γ", logSearchMode: .filter,
            logSourceFilter: .all, minimumLogSeverity: severity, mutedLogTargetIDs: muted,
            processLogsOnly: true, hasDirectProcessSources: true, hasUnifiedSource: false)
        let expected = rows.filter {
            !muted.contains($0.targetID!) && $0.severity >= severity && ($0.category == "Γ" || $0.message == "γ")
        }
        #expect(actual.map(\.sequence) == expected.map(\.sequence))
    }
}

@Test func coldParallelProjectionPreservesUnicodeAndAppendOrdering() async throws {
    let params = RuntimeStoreSearchIndexCache.Projection(request: UUID(), sources: [.supervised],
        muted: [], filter: .all, severity: .debug, processOnly: true, mode: .find)
    let request = LogProjectionRequest(projection: params, query: "γ", expanded: [], modes: [:])
    let worker = LogProjectionWorker()
    for start in [0, 139] {
        let rows = (start..<(start + 4101)).map { i in
            LogEntry(sequence: UInt64(i+1), source: .supervised, message: ["🙂Γγ","Γ","abc"][i % 3])
        }
        let result = try await worker.resolve(ProcessLogSessionSnapshot(entries: rows), request: request)
        #expect(result.index.matches == LogSearchHighlighter.buildMatchIndex(entries: rows, query: "γ").matches)
    }
}
