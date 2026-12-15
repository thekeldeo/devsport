import AppKit
import DevBarCore
import SwiftUI

/// A page holds only corrections to the estimated height. Entries are indexed
/// by logical position so removing the retained prefix never shifts survivors.
struct LogHeightMap {
    private static let width = 128
    private static let estimate: CGFloat = 24
    private struct Page {
        var corrections: [Int: CGFloat] = [:]
        var sum: CGFloat = 0
    }
    private var pages: [Int: Page] = [:]
    private var origin = 0
    private(set) var count = 0

    mutating func reset(count: Int) {
        self = Self()
        self.count = count
    }

    mutating func roll(drop: Int, count: Int) {
        origin += drop
        self.count = count
        let first = origin / Self.width
        for key in pages.keys where key < first { pages.removeValue(forKey: key) }
    }

    mutating func measure(_ row: Int, height: CGFloat) {
        let slot = row + origin
        let page = slot / Self.width
        let extra = height - Self.estimate
        if let existing = pages[page]?.corrections[slot] {
            if existing == extra { return }
        } else if extra == 0 {
            return
        }
        var value = pages[page] ?? Page()
        value.sum += extra - (value.corrections.updateValue(extra, forKey: slot) ?? 0)
        pages[page] = value
    }

    func y(_ row: Int) -> CGFloat {
        let end = row + origin
        var y = CGFloat(row) * Self.estimate
        for (key, page) in pages where key <= end / Self.width {
            if key > origin / Self.width && key < end / Self.width { y += page.sum }
            else { for (slot, extra) in page.corrections where slot >= origin && slot < end { y += extra } }
        }
        return y
    }

    func row(at offset: CGFloat) -> Int {
        var lo = 0, hi = count
        while lo < hi {
            let mid = (lo + hi) / 2
            if y(mid + 1) <= offset { lo = mid + 1 } else { hi = mid }
        }
        return min(lo, max(0, count - 1))
    }
}

private final class LogDocument: NSView {
    weak var viewport: PagedLogView?
    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {
        viewport?.clearTextSelection()
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }
}

final class PagedLogView: NSScrollView {
    private static let dragThresholdPoints: CGFloat = 3.0

    private let canvas = LogDocument()
    private var state: LogViewport
    private var heights = LogHeightMap()
    private var cells: [UInt64: NativeLogCell] = [:]
    private var spare = [NativeLogCell]()
    private var updating = false
    private var measuredSize = NSSize.zero
    private var follows = true
    private var lastSeen: UInt64?
    private var refreshPending = false
    private let latest = NSButton(title: "Jump to latest", target: nil, action: nil)
    private var rows: LogRows { state.entries }
    private var textSelection: LogTextSelection?
    private var dragAnchor: LogTextPoint?
    private weak var dragAnchorCell: NativeLogCell?
    private var dragStartWindowPoint: NSPoint = .zero
    private var dragExceededThreshold = false
    override var acceptsFirstResponder: Bool { true }

    var anchor: (id: UInt64, offset: CGFloat) {
        guard !rows.isEmpty else { return (0, 0) }
        let index = heights.row(at: contentView.bounds.minY)
        return (rows[index].sequence, contentView.bounds.minY - heights.y(index))
    }

    init(_ state: LogViewport) {
        self.state = state
        super.init(frame: .zero)
        hasVerticalScroller = true
        drawsBackground = false
        canvas.viewport = self
        documentView = canvas
        state.store.activeLogTextSelectionProvider = { [weak self] in
            self?.selectedText() ?? ""
        }
        latest.target = self
        latest.action = #selector(resume)
        latest.isHidden = true
        addSubview(latest)
        heights.reset(count: rows.count)
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification,
                                               object: contentView)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        #if CONSOLE_BENCHMARK
        ConsoleBenchmark.layouts += 1
        ConsoleTrace.event("LogLayoutBegin")
        defer { ConsoleTrace.event("LogLayoutEnd") }
        #endif
        super.layout()
        if measuredSize != contentSize { update(anchor: anchor) }
        latest.frame = NSRect(x: max(0, bounds.width-176), y: isFlipped ? bounds.height-42 : 10, width: 160, height: 30)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if state.store.consoleDetailTab == .logs {
            let responder = window?.firstResponder
            let viewportFocused = responder === self || responder === canvas
            let fieldEditorFocused = (responder as? NSTextView)?.isDescendant(of: canvas) == true
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let key = event.charactersIgnoringModifiers?.lowercased()
            if (viewportFocused || fieldEditorFocused), modifiers == .command, key == "c" {
                let dragged = selectedText()
                if !dragged.isEmpty {
                    state.store.copyRawTextToClipboard(dragged)
                    return true
                }
                if !state.store.selectedLogEntryIDs.isEmpty {
                    state.store.copyDisplayedLogs(.selected)
                    return true
                }
            }
            if (viewportFocused || fieldEditorFocused), !state.store.selectedLogEntryIDs.isEmpty,
               modifiers == [.command, .shift], key == "n" {
                state.store.sendLogEntriesToNotes()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    func selectedText() -> String {
        guard let textSelection, !textSelection.isEmpty, !rows.isEmpty else { return "" }
        let (start, end) = textSelection.normalized
        let startIndex = rows.lowerBound(start.sequence)
        let endIndex = min(rows.count, rows.lowerBound(end.sequence &+ 1))
        guard startIndex < endIndex else { return "" }
        return textSelection.extractText(from: rows[startIndex..<endIndex]) { $0.message }
    }

    func clearTextSelection() {
        guard textSelection != nil else { return }
        textSelection = nil
        updateVisibleTextSelectionHighlights()
    }

    func selectWord(atCanvasPoint canvasPoint: NSPoint, in cell: NativeLogCell) {
        guard let word = cell.wordSelection(atCanvasPoint: canvasPoint) else { return }
        window?.makeFirstResponder(canvas)
        textSelection = word
        updateVisibleTextSelectionHighlights()
    }

    func beginDragSelection(with event: NSEvent, in cell: NativeLogCell) {
        let canvasPoint = canvas.convert(event.locationInWindow, from: nil)
        dragAnchor = cell.textPoint(atCanvasPoint: canvasPoint)
        dragAnchorCell = cell
        dragStartWindowPoint = event.locationInWindow
        dragExceededThreshold = false
    }

    func continueDragSelection(with event: NSEvent) {
        guard let anchorPoint = dragAnchor else { return }
        if !dragExceededThreshold {
            let distance = hypot(
                event.locationInWindow.x - dragStartWindowPoint.x,
                event.locationInWindow.y - dragStartWindowPoint.y
            )
            guard distance >= Self.dragThresholdPoints else { return }
            dragExceededThreshold = true
            window?.makeFirstResponder(canvas)
        }

        let clipPoint = contentView.convert(event.locationInWindow, from: nil)
        if clipPoint.y < contentView.bounds.minY {
            let delta = max(-24, clipPoint.y - contentView.bounds.minY)
            let nextY = max(0, contentView.bounds.minY + delta)
            contentView.scroll(to: NSPoint(x: 0, y: nextY))
            reflectScrolledClipView(contentView)
            update(anchor: anchor)
        } else if clipPoint.y > contentView.bounds.maxY {
            let delta = min(24, clipPoint.y - contentView.bounds.maxY)
            let maxScroll = max(0, canvas.frame.height - contentView.bounds.height)
            let nextY = min(maxScroll, contentView.bounds.minY + delta)
            contentView.scroll(to: NSPoint(x: 0, y: nextY))
            reflectScrolledClipView(contentView)
            update(anchor: anchor)
        }

        let canvasPoint = canvas.convert(event.locationInWindow, from: nil)
        guard let targetCell = visibleCell(atCanvasY: canvasPoint.y) else { return }
        let head = targetCell.textPoint(atCanvasPoint: canvasPoint)
        textSelection = LogTextSelection(anchor: anchorPoint, head: head)
        updateVisibleTextSelectionHighlights()
    }

    func endDragSelection(with event: NSEvent) {
        defer {
            dragAnchor = nil
            dragAnchorCell = nil
            dragExceededThreshold = false
        }
        if !dragExceededThreshold {
            clearTextSelection()
            dragAnchorCell?.select(event)
        } else if textSelection?.isEmpty == true {
            clearTextSelection()
        }
    }

    private func visibleCell(atCanvasY y: CGFloat) -> NativeLogCell? {
        let visible = cells.values
            .filter { !$0.isHidden && !$0.isExpandedCell && $0.superview === canvas }
            .sorted { $0.frame.minY < $1.frame.minY }
        guard let first = visible.first, let last = visible.last else { return nil }
        if y <= first.frame.minY { return first }
        if y >= last.frame.maxY { return last }
        if let containing = visible.first(where: { y >= $0.frame.minY && y <= $0.frame.maxY }) {
            return containing
        }
        return visible.min(by: { abs($0.frame.midY - y) < abs($1.frame.midY - y) })
    }

    private func updateVisibleTextSelectionHighlights() {
        for cell in cells.values {
            cell.applyTextSelection(textSelection)
        }
    }

    @objc private func resume() {
        follows = true
        state.store.isLogTailPaused = false
        update()
    }

    @objc private func moved() {
        guard !updating, measuredSize == contentSize else { return }
        if !state.paused {
            let distanceFromBottom = canvas.frame.height - contentView.bounds.maxY
            follows = follows ? distanceFromBottom <= 0.5 : distanceFromBottom < 4
        }
        update(anchor: anchor)
    }

    func apply(_ next: LogViewport) {
        next.store.activeLogTextSelectionProvider = { [weak self] in
            self?.selectedText() ?? ""
        }
        guard next.store.consoleDetailTab == .logs else { return }
        let old = rows
        let new = next.entries
        if new.isEmpty {
            textSelection = nil
            for cell in cells.values {
                cell.recycle()
                spare.append(cell)
            }
            cells.removeAll(keepingCapacity: true)
            heights.reset(count: 0)
            follows = !next.paused
            lastSeen = nil
            state = next
            if canvas.frame.size != contentSize {
                canvas.setFrameSize(contentSize)
            }
            latest.isHidden = true
            return
        }
        if state.sessionID == next.sessionID &&
            old.count == new.count &&
            old.first?.sequence == new.first?.sequence &&
            old.last?.sequence == new.last?.sequence &&
            state.showService == next.showService &&
            state.query == next.query &&
            state.active == next.active &&
            state.selection == next.selection &&
            state.expanded == next.expanded &&
            state.paused == next.paused &&
            state.findToken == next.findToken {
            state = next
            return
        }
        let sessionChanged = state.sessionID != next.sessionID
        let saved: (id: UInt64, offset: CGFloat)? = sessionChanged ? nil : anchor
        if !sessionChanged && !old.isEmpty {
            let drop = old.lowerBound(new[0].sequence)
            let overlap = old.count - drop
            if overlap > 0 && overlap <= new.count && old[drop].sequence == new[0].sequence &&
                new[overlap - 1].sequence == old.last?.sequence && state.query == next.query {
                heights.roll(drop: drop, count: new.count)
            } else {
                heights.reset(count: new.count)
            }
        } else {
            heights.reset(count: new.count)
        }
        if sessionChanged {
            follows = !next.paused
            lastSeen = nil
            textSelection = nil
        }
        if state.paused && !next.paused { follows = true }
        let find = state.findToken != next.findToken ? next.store.searchScrollTargetSequence : nil
        if find != nil { follows = false }
        if state.query != next.query && !next.paused && find == nil { follows = true }
        state = next
        update(anchor: saved, find: find)
    }

    private func scheduleRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(16))
            guard let self else { return }
            self.refreshPending = false
            self.update(anchor: self.anchor)
        }
    }

    private func update(anchor: (id: UInt64, offset: CGFloat)? = nil, find: UInt64? = nil) {
        guard state.store.consoleDetailTab == .logs else { return }
        let width = contentSize.width, height = contentSize.height
        guard !updating, width > 60, height > 0, !rows.isEmpty else { return }
        updating = true
        defer { updating = false }
        if width != measuredSize.width { heights.reset(count: rows.count) }
        measuredSize = contentSize
        let tail = follows && !state.paused
        let id = find ?? anchor?.id ?? rows[0].sequence
        let target = min(rows.lowerBound(id), rows.count - 1)
        let offset = rows[target].sequence == id ? anchor?.offset ?? 0 : 0
        // Walk backwards from the newest row only until the visible strip is
        // covered. Reassign outgoing cells directly without detaching views.
        let tentative = tail ? max(0, rows.count - Int(ceil(height / 21)) - 1) :
            max(0, target - (find == nil ? 1 : Int(ceil(height / 40))))
        let end = min(rows.count, tentative + Int(ceil(height / 21)) + 4)
        let needed = Set(rows[tentative..<end].map(\.sequence))
        for (id, cell) in cells where !needed.contains(id) {
            cell.recycle()
            cells[id] = nil
            spare.append(cell)
        }
        var measured = [(Int, NativeLogCell, CGFloat)]()
        var covered: CGFloat = 0
        let lastNeeded = height + max(0, offset) + 48
        for j in tentative..<end {
            let i = tail ? end - 1 - (j - tentative) : j
            let entry = rows[i]
            let cell: NativeLogCell
            if let existing = cells[entry.sequence] { cell = existing }
            else {
                if let recycled = spare.popLast() { cell = recycled }
                else {
                    cell = NativeLogCell(frame: .zero)
                    cell.refresh = { [weak self] in self?.scheduleRefresh() }
                    canvas.addSubview(cell)
                }
                cells[entry.sequence] = cell
            }
            let h = cell.configure(state.row(entry), width: width - 12)
            cell.applyTextSelection(textSelection)
            heights.measure(i, height: h + 2)
            measured.append((i, cell, h))
            covered += h + 2
            if tail && covered >= height + 24 { break }
            if !tail && find == nil && i >= target && covered >= lastNeeded + (measured.first?.2 ?? 0) { break }
        }
        if tail { measured.reverse() }
        let first = measured.first?.0 ?? tentative
        if first > tentative {
            for i in tentative..<first {
                if let old = cells.removeValue(forKey: rows[i].sequence) {
                    old.recycle()
                    spare.append(old)
                }
            }
        }
        if let last = measured.last?.0, last + 1 < end {
            for i in (last+1)..<end {
                if let old = cells.removeValue(forKey: rows[i].sequence) {
                    old.recycle()
                    spare.append(old)
                }
            }
        }
        var y = heights.y(first)
        for (_, cell, h) in measured {
            let targetFrame = NSRect(x: 6, y: y, width: width - 12, height: h)
            if cell.frame != targetFrame {
                cell.frame = targetFrame
            }
            y += h + 2
        }
        let nextCanvasSize = NSSize(width: width, height: max(height, heights.y(rows.count)))
        if canvas.frame.size != nextCanvasSize {
            canvas.setFrameSize(nextCanvasSize)
        }
        let bottom = max(0, canvas.frame.height - height)
        let wanted = tail ? bottom : heights.y(target) + (find == nil ? offset : -height / 2)
        let clampedWanted = min(bottom, max(0, wanted))
        if find != nil || abs(contentView.bounds.minY - clampedWanted) > 0.5 {
            contentView.scroll(to: NSPoint(x: 0, y: clampedWanted))
            reflectScrolledClipView(contentView)
        }
        latest.isHidden = tail
        if tail { lastSeen = rows.last?.sequence }
        else {
            let unseen = lastSeen.map { rows.count - rows.lowerBound($0 &+ 1) } ?? 0
            latest.title = unseen > 0 ? "\(unseen) new • Latest" : "Jump to latest"
        }
        #if CONSOLE_BENCHMARK
        ConsoleBenchmark.offset = contentView.bounds.minY
        #endif
    }
}
