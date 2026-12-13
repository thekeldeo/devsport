/// A value snapshot shares all completed pages with the writer. Only the
/// unfinished page and the directory can be copied by a subsequent append.
struct LogPages<Element: Sendable>: RandomAccessCollection, Sendable {
    private static var width: Int { 128 }
    private var sealed: [[Element]] = []
    private var tail: [Element] = []
    private var head = 0
    private(set) var count = 0
    var startIndex: Int { 0 }
    var endIndex: Int { count }
    #if DEBUG
    func sharesCompletedPages(with other: Self) -> Bool {
        sealed.count == other.sealed.count && zip(sealed, other.sealed).allSatisfy { first, second in
            first.withUnsafeBufferPointer { a in
                second.withUnsafeBufferPointer { b in a.baseAddress == b.baseAddress }
            }
        }
    }
    #endif
    var sharedTailUpperBound: Int { tail.count }

    subscript(index: Int) -> Element {
        precondition(indices.contains(index))
        let offset = head + index
        let page = offset / Self.width
        let slot = offset % Self.width
        return page < sealed.count ? sealed[page][slot] : tail[slot]
    }

    mutating func append(_ element: Element) {
        tail.append(element)
        count += 1
        if tail.count == Self.width {
            sealed.append(tail)
            tail = []
        }
    }

    mutating func trim(to capacity: Int) {
        precondition(capacity >= 0)
        guard count > capacity else { return }
        guard capacity > 0 else { self = Self(); return }
        head += count - capacity
        count = capacity
        let expired = head / Self.width
        if expired > 0 {
            sealed.removeFirst(expired)
            head %= Self.width
        }
    }
}

extension LogPages: Equatable where Element: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.count == rhs.count && lhs.elementsEqual(rhs)
    }
}

/// Read-only presentation snapshots. Unfiltered views can index sealed pages
/// directly without bridging the entire session to a contiguous array.
public struct LogRows: RandomAccessCollection, Sendable {
    private let pages: LogPages<LogEntry>
    private let filtered: [LogEntry]?
    public var startIndex: Int { 0 }
    public var endIndex: Int { filtered?.count ?? pages.count }
    init(pages: LogPages<LogEntry>, filtered: [LogEntry]?) {
        self.pages = pages
        self.filtered = filtered
    }
    public subscript(index: Int) -> LogEntry { filtered?[index] ?? pages[index] }

    public func lowerBound(_ id: UInt64) -> Int {
        var lo = 0, hi = count
        while lo < hi {
            let mid = (lo + hi) / 2
            if self[mid].sequence < id { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}
