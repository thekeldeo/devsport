import Foundation

public struct LogDecoration: Sendable {
    public let sequence: UInt64
    public let badge: StructuredLogBadgeInfo?
    public let parsed: ParsedStructuredLogContent?
    public let nested: (formatted: String, tokens: [StructuredToken])?
}

/// Owned by one RuntimeStore. Sequences are unique across its sessions.
/// A cached empty decoration is a negative result, distinct from a cache miss.
public actor LogDecorations {
    private final class Box {
        let value: LogDecoration
        init(_ value: LogDecoration) { self.value = value }
    }
    private let cache = NSCache<NSNumber, Box>()
    private let budget: Int
    private var oldest: UInt64 = 0
    private var keysByPage = [UInt64: Set<UInt64>]()
    private(set) var computations = 0

    public init(budget: Int = 16 * 1024 * 1024) {
        self.budget = budget
        cache.totalCostLimit = budget
        cache.countLimit = 10000
    }

    // Only track rows actually prepared. A late eviction task can never
    // remove a newer session, and an old copy action cannot refill the cache.
    func expire(before first: UInt64) {
        guard first > oldest else { return }
        oldest = first
        for page in keysByPage.keys where page <= first / 128 {
            guard let keys = keysByPage.removeValue(forKey: page) else { continue }
            for id in keys {
                if id < first {
                    cache.removeObject(forKey: NSNumber(value: id))
                } else {
                    keysByPage[page, default: []].insert(id)
                }
            }
        }
    }

    public func prepare(_ entry: LogEntry, expanded: Bool) throws -> LogDecoration {
        try Task.checkCancellation()
        let key = NSNumber(value: entry.sequence)
        let previous = cache.object(forKey: key)?.value
        if let previous, !expanded || previous.badge == nil || previous.parsed != nil { return previous }
        computations += 1
        let badge = previous?.badge ?? LogStructuredContentParser.detectBadgeInfo(in: entry.message)
        try Task.checkCancellation()
        let parsed = expanded && badge != nil ? LogStructuredContentParser.parse(entry.message) : nil
        try Task.checkCancellation()
        let nested = parsed.flatMap { value in
            value.hasEmbeddedJSON ? LogStructuredContentParser.formatJSONWithExpandedNestedStrings(value.rawPayload) : nil
        }
        try Task.checkCancellation()
        let result = LogDecoration(sequence: entry.sequence, badge: badge, parsed: parsed, nested: nested)
        var cost = 256
        if let parsed {
            cost += parsed.rawPayload.utf8.count + 2 * parsed.formattedPayload.utf8.count
            cost += parsed.tokens.count * MemoryLayout<StructuredToken>.stride
            for field in parsed.embeddedFields {
                cost += field.rawPayload.utf8.count + 2 * field.formattedPayload.utf8.count
                cost += field.tokens.count * MemoryLayout<StructuredToken>.stride
            }
        }
        if let nested {
            cost += 2 * nested.formatted.utf8.count + nested.tokens.count * MemoryLayout<StructuredToken>.stride
        }
        if cost <= budget && entry.sequence >= oldest {
            cache.setObject(Box(result), forKey: key, cost: cost)
            keysByPage[entry.sequence / 128, default: []].insert(entry.sequence)
        }
        return result
    }
}
