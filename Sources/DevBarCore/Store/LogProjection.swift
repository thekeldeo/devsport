import Foundation

struct LogProjectionRequest: Equatable, Sendable {
    let projection: RuntimeStoreSearchIndexCache.Projection
    let query: String
    let expanded: Set<UInt64>
    let modes: [UInt64: StructuredLogExpandedMode]
}

struct LogProjectionResult: Sendable {
    let request: LogProjectionRequest
    let revision: UInt64
    let entries: [LogEntry]
    let index: LogSearchIndex
    let hasErrors: Bool
}

/// Each parameter generation owns independent caches. Revising the tail reuses
/// both caches and never restarts an in-flight full scan.
actor LogProjectionWorker {
    private let filter = RuntimeStoreFilteredLogCache()
    private let search = RuntimeStoreSearchIndexCache()

    private var cold = true

    // Split a cold scan into at most four cancellable strips. Append revisions
    // continue through the incremental index without rescanning retained rows.
    private static func counts(_ rows: [LogEntry], _ query: String) async throws -> [Int] {
        try await withThrowingTaskGroup(of: (Int, [Int]).self) { group in
            let width = (rows.count + 3) / 4
            for start in stride(from: 0, to: rows.count, by: width) {
                group.addTask {
                    var counts = [Int]()
                    for i in start..<min(rows.count, start + width) {
                        if i.isMultiple(of: 64) { try Task.checkCancellation() }
                        counts.append(LogSearchHighlighter.matchRanges(in: rows[i].message, query: query).count)
                    }
                    return (start, counts)
                }
            }
            var result = Array(repeating: 0, count: rows.count)
            for try await (start, counts) in group {
                result.replaceSubrange(start..<(start+counts.count), with: counts)
            }
            return result
        }
    }

    func resolve(_ snapshot: ProcessLogSessionSnapshot, request: LogProjectionRequest) async throws -> LogProjectionResult {
        try Task.checkCancellation()
        let params = request.projection
        let rows = filter.resolve(entries: snapshot.entries, logSearchQuery: request.query,
            logSearchMode: params.mode, logSourceFilter: params.filter, minimumLogSeverity: params.severity,
            mutedLogTargetIDs: params.muted, processLogsOnly: params.processOnly,
            hasDirectProcessSources: params.sources.contains { $0 != .unifiedLog },
            hasUnifiedSource: params.sources.contains(.unifiedLog))
        try Task.checkCancellation()
        let counts = cold && rows.count >= 2048 && !request.query.isEmpty
            ? try await Self.counts(rows, request.query) : nil
        try Task.checkCancellation()
        cold = false
        let index = request.query.isEmpty ? LogSearchIndex() : search.resolve(
            projection: params, entries: rows, query: request.query, expandedIDs: request.expanded,
            expandedModes: request.modes, initialCounts: counts, payloadProvider: {
                var result = [UInt64: String]()
                for id in request.expanded {
                    guard let row = rows.first(where: { $0.sequence == id }),
                          let parsed = LogStructuredContentParser.parse(row.message) else { continue }
                    switch request.modes[id] ?? .primary {
                    case .primary: result[id] = parsed.formattedPayload
                    case .embeddedSQL: result[id] = parsed.embeddedSQLFields.first?.formattedPayload ?? parsed.formattedPayload
                    case .expandedNestedJSON:
                        result[id] = LogStructuredContentParser.formatJSONWithExpandedNestedStrings(parsed.rawPayload)?.formatted ?? parsed.formattedPayload
                    }
                }
                return result
            })
        try Task.checkCancellation()
        return LogProjectionResult(request: request, revision: snapshot.revision, entries: rows, index: index,
                                   hasErrors: rows.contains { $0.severity >= .error })
    }
}
