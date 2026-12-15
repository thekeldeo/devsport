import AppKit
import SwiftUI
import DevBarCore

private final class RowMenuItem: NSMenuItem {
    private let performAction: () -> Void
    init(_ title: String, perform: @escaping () -> Void) {
        performAction = perform
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func invoke() { performAction() }
}

private final class NonInteractiveMessageField: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class NativeLogCell: NSView {
    private static let messageFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
    private static let headerFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
    private static let serviceLabelFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .bold)
    private static let spacerFont = NSFont.systemFont(ofSize: 10)
    private static let measureParagraph: NSMutableParagraphStyle = {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byCharWrapping
        return paragraph
    }()
    private static let measureAttributes: [NSAttributedString.Key: Any] = [
        .font: messageFont,
        .paragraphStyle: measureParagraph
    ]
    private static let singleLineHeight: CGFloat = ceil(
        ("Ag" as NSString).boundingRect(
            with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: measureAttributes
        ).height
    )
    private static let monoCharWidth: CGFloat = ("M" as NSString).size(withAttributes: [.font: messageFont]).width
    private static let maxCollapsedDisplayCharacters = 2_000

    private static func collapsedDisplayText(for message: String) -> String {
        guard message.count > maxCollapsedDisplayCharacters else { return message }
        return String(message.prefix(maxCollapsedDisplayCharacters)) + "… (\(message.count) chars)"
    }

    override var isFlipped: Bool { true }
    private let message = NonInteractiveMessageField(wrappingLabelWithString: "")
    private let badge = NSButton(title: "", target: nil, action: nil)
    private let sql = NSButton(title: "SQL", target: nil, action: nil)
    private var header: NSAttributedString?
    private var headerWidth: CGFloat = 0
    private var displayText: String = ""
    private var searchHighlightRanges: [NSRange] = []
    private var activeSearchMatchIndex: Int?
    private var textSelectionRange: NSRange?
    private var cachedTextLayout: (
        text: String,
        width: CGFloat,
        storage: NSTextStorage,
        manager: NSLayoutManager,
        container: NSTextContainer
    )?
    private var hosted: NSHostingView<ConsoleLogRowView>?
    private var value: ConsoleLogRowView?
    private var pending: Task<Void, Never>?
    private var info: StructuredLogBadgeInfo?
    private var height: CGFloat = 0
    private var width: CGFloat = 0
    private var messageX: CGFloat = 0
    var refresh: (() -> Void)?

    var entrySequence: UInt64? {
        value?.entry.sequence
    }

    var isExpandedCell: Bool {
        value?.isExpanded == true
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        message.font = Self.messageFont
        message.isSelectable = false
        message.isEditable = false
        message.maximumNumberOfLines = 0
        message.lineBreakMode = .byCharWrapping
        addSubview(message)
        for button in [badge, sql] {
            button.isHidden = true
            button.controlSize = .mini
            button.bezelStyle = .rounded
            button.target = self
            button.action = #selector(expand(_:))
            addSubview(button)
        }
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }

    func recycle() {
        pending?.cancel()
        value = nil
        searchHighlightRanges = []
        activeSearchMatchIndex = nil
        textSelectionRange = nil
        cachedTextLayout = nil
        message.isHidden = true
        badge.isHidden = true
        sql.isHidden = true
        hosted?.removeFromSuperview()
        hosted = nil
        isHidden = true
    }

    func configure(_ row: ConsoleLogRowView, width: CGFloat) -> CGFloat {
        if value == row && width == self.width && height > 0 { return height }
        #if CONSOLE_BENCHMARK
        ConsoleBenchmark.configured += 1
        ConsoleBenchmark.heights += 1
        #endif
        self.width = width
        isHidden = false
        let changesEntry = value?.entry.sequence != row.entry.sequence
        let changesMessage = changesEntry || value?.isExpanded != row.isExpanded
            || value?.showServiceBadge != row.showServiceBadge || value?.searchQuery != row.searchQuery
            || value?.activeMessageMatch != row.activeMessageMatch
        value = row
        if row.isExpanded {
            pending?.cancel()
            searchHighlightRanges = []
            textSelectionRange = nil
            cachedTextLayout = nil
            message.isHidden = true
            badge.isHidden = true
            sql.isHidden = true
            if hosted == nil {
                let host = NSHostingView(rootView: row)
                addSubview(host)
                hosted = host
            } else { hosted?.rootView = row }
            height = max(320, 285 + measure(row.entry.message, width: max(40, width-360)))
            hosted?.frame = NSRect(x: 0, y: 0, width: width, height: height)
            return height
        }
        hosted?.removeFromSuperview()
        hosted = nil
        message.isHidden = false
        let entry = row.entry
        if changesMessage {
            pending?.cancel()
            info = nil
            searchHighlightRanges = []
            activeSearchMatchIndex = row.activeMessageMatch
            cachedTextLayout = nil
            let title = NSMutableAttributedString()
            func append(_ label: String, _ color: Color, font: NSFont = Self.headerFont) {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: NSColor(color)]
                title.append(NSAttributedString(string: label, attributes: attrs))
                title.append(NSAttributedString(string: "  ", attributes: [.font: Self.spacerFont]))
            }
            append(entry.formattedTimestamp, .secondary)
            if row.showServiceBadge, let label = entry.serviceLabel {
                let color = consoleServiceToneColor(for: entry.serviceColorIndex ?? 0)
                append("[\(label)]", color, font: Self.serviceLabelFont)
            }
            if entry.source != .supervised {
                append(entry.source.shortBadgeLabel, consoleSourceTone(entry.source))
            }
            append(entry.severity.displayName, consoleSeverityColor(entry.severity))
            if let subsystem = entry.subsystem {
                append("[\(subsystem)\(entry.category.map { ":\($0)" } ?? "")]", .secondary)
            }
            header = title
            headerWidth = ceil(title.size().width)
            let collapsedText = Self.collapsedDisplayText(for: entry.message)
            displayText = collapsedText
            applyMessageAttributes()
            setAccessibilityLabel(title.string)
            let decorations = row.store.logDecorations
            let query = row.searchQuery
            let active = row.activeMessageMatch
            let mightHaveStructure = LogStructuredContentParser.mightContainStructuredContent(entry.message)
            if !query.isEmpty || mightHaveStructure {
                pending = Task { [weak self] in
                    let prepared = mightHaveStructure ? (try? await decorations.prepare(entry, expanded: false)) : nil
                    guard !Task.isCancelled else { return }
                    let ranges = query.isEmpty ? [] : await Task.detached(priority: .userInitiated) {
                        LogSearchHighlighter.matchRanges(in: collapsedText, query: query).map { NSRange($0, in: collapsedText) }
                    }.value
                    guard !Task.isCancelled, let self, self.value?.entry.sequence == entry.sequence else { return }
                    if let badge = prepared?.badge {
                        self.info = badge
                        self.height = 0
                        self.refresh?()
                    }
                    if !ranges.isEmpty {
                        self.searchHighlightRanges = ranges
                        self.activeSearchMatchIndex = active
                        self.applyMessageAttributes()
                    }
                }
            }
        }
        badge.isHidden = info == nil
        sql.isHidden = info?.hasEmbeddedSQL != true
        let reserved: CGFloat = badge.isHidden ? 0 : (sql.isHidden ? 56 : 104)
        let fullHeaderWidth = headerWidth
        let inline = width >= fullHeaderWidth + reserved + 12 + LogRowMetrics.minimumInlineMessageWidth
        badge.title = info?.primaryKind.pillLabel ?? ""
        if inline {
            let headerWidth = fullHeaderWidth
            badge.frame = NSRect(x: headerWidth + 5, y: 0, width: 52, height: 20)
            sql.frame = NSRect(x: headerWidth + 58, y: 0, width: 44, height: 20)
            messageX = 6 + reserved + headerWidth
            let available = max(30, width - messageX - 6)
            height = max(20, measure(displayText, width: available) + 4)
            message.frame = NSRect(x: messageX, y: 2, width: available, height: height - 4)
        } else {
            let headerWidth = min(fullHeaderWidth, max(0, width - reserved - 10))
            badge.frame = NSRect(x: headerWidth + 5, y: 0, width: 52, height: 20)
            sql.frame = NSRect(x: headerWidth + 58, y: 0, width: 44, height: 20)
            messageX = 5
            let available = max(30, width - 10)
            let messageHeight = measure(displayText, width: available)
            height = 22 + messageHeight + 4
            message.frame = NSRect(x: messageX, y: 22, width: available, height: messageHeight)
        }
        needsDisplay = true
        return height
    }

    func applyTextSelection(_ selection: LogTextSelection?) {
        guard let row = value, !row.isExpanded else {
            if textSelectionRange != nil {
                textSelectionRange = nil
            }
            return
        }
        let nextRange = selection?.characterRange(
            forSequence: row.entry.sequence,
            textLength: (displayText as NSString).length
        )
        guard nextRange != textSelectionRange else { return }
        textSelectionRange = nextRange
        applyMessageAttributes()
    }

    func textPoint(atCanvasPoint canvasPoint: NSPoint) -> LogTextPoint {
        guard let entry = value?.entry else {
            return LogTextPoint(sequence: 0, charOffset: 0)
        }
        let nsLength = (displayText as NSString).length
        guard nsLength > 0 else {
            return LogTextPoint(sequence: entry.sequence, charOffset: 0)
        }
        let local = convert(canvasPoint, from: superview)
        if local.y < message.frame.minY {
            return LogTextPoint(sequence: entry.sequence, charOffset: 0)
        }
        if local.y > message.frame.maxY {
            return LogTextPoint(sequence: entry.sequence, charOffset: nsLength)
        }
        let (_, manager, container) = textLayout(forWidth: message.frame.width)
        let msgPoint = NSPoint(
            x: max(0, min(message.frame.width, local.x - message.frame.minX)),
            y: max(0, min(message.frame.height, local.y - message.frame.minY))
        )
        var fraction: CGFloat = 0
        let glyphIndex = manager.glyphIndex(
            for: msgPoint,
            in: container,
            fractionOfDistanceThroughGlyph: &fraction
        )
        var charIndex = manager.characterIndexForGlyph(at: glyphIndex)
        if fraction > 0.5 && charIndex < nsLength {
            let seqRange = (displayText as NSString).rangeOfComposedCharacterSequence(at: charIndex)
            charIndex = seqRange.location + seqRange.length
        }
        return LogTextPoint(
            sequence: entry.sequence,
            charOffset: min(nsLength, max(0, charIndex))
        )
    }

    func wordSelection(atCanvasPoint canvasPoint: NSPoint) -> LogTextSelection? {
        guard let entry = value?.entry, !displayText.isEmpty else { return nil }
        let point = textPoint(atCanvasPoint: canvasPoint)
        let nsText = displayText as NSString
        let length = nsText.length
        guard length > 0 else { return nil }

        let idx = min(length - 1, max(0, point.charOffset))
        let wordSet = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))
        func isWordChar(at offset: Int) -> Bool {
            let code = nsText.character(at: offset)
            return UnicodeScalar(code).map { wordSet.contains($0) } ?? false
        }

        if !isWordChar(at: idx) {
            let range = nsText.rangeOfComposedCharacterSequence(at: idx)
            return LogTextSelection(
                anchor: LogTextPoint(sequence: entry.sequence, charOffset: range.location),
                head: LogTextPoint(sequence: entry.sequence, charOffset: range.location + range.length)
            )
        }

        var start = idx
        while start > 0 && isWordChar(at: start - 1) {
            start -= 1
        }
        var end = idx + 1
        while end < length && isWordChar(at: end) {
            end += 1
        }
        return LogTextSelection(
            anchor: LogTextPoint(sequence: entry.sequence, charOffset: start),
            head: LogTextPoint(sequence: entry.sequence, charOffset: end)
        )
    }

    private func textLayout(forWidth width: CGFloat) -> (NSTextStorage, NSLayoutManager, NSTextContainer) {
        let targetWidth = max(1, width)
        if let cached = cachedTextLayout,
           cached.text == displayText,
           abs(cached.width - targetWidth) < 0.5 {
            return (cached.storage, cached.manager, cached.container)
        }
        let storage = NSTextStorage(string: displayText, attributes: Self.measureAttributes)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: targetWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 2
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        cachedTextLayout = (displayText, targetWidth, storage, manager, container)
        return (storage, manager, container)
    }

    private func applyMessageAttributes() {
        guard let entry = value?.entry else { return }
        let baseColor = NSColor(entry.severity >= .error ? consoleSeverityColor(entry.severity) : .primary)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: Self.messageFont,
            .paragraphStyle: Self.measureParagraph,
            .foregroundColor: baseColor
        ]
        let text = NSMutableAttributedString(string: displayText, attributes: attrs)
        let maxLen = text.length
        for (i, range) in searchHighlightRanges.enumerated() where range.location + range.length <= maxLen {
            let color = NSColor(i == activeSearchMatchIndex
                ? LogSearchHighlighter.defaultActiveBackground
                : LogSearchHighlighter.defaultMatchBackground)
            text.addAttribute(.backgroundColor, value: color, range: range)
        }
        if let selRange = textSelectionRange,
           selRange.location >= 0,
           selRange.length > 0,
           selRange.location + selRange.length <= maxLen {
            text.addAttribute(.backgroundColor, value: NSColor.selectedTextBackgroundColor, range: selRange)
        }
        message.attributedStringValue = text
    }

    private func measure(_ text: String, width: CGFloat) -> CGFloat {
        if text.isEmpty { return Self.singleLineHeight }
        let usableWidth = max(1, width - 8)
        if text.utf8.allSatisfy({ $0 >= 32 && $0 < 127 }) &&
            CGFloat(text.utf8.count) * Self.monoCharWidth <= usableWidth {
            return Self.singleLineHeight
        }
        return ceil((text as NSString).boundingRect(with: NSSize(width: max(1, width - 6), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: Self.measureAttributes).height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let value, !value.isExpanded else { return }
        if value.isSelected {
            NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
            bounds.fill()
        }
        #if CONSOLE_BENCHMARK
        if ConsoleBenchmark.awaitingLogDraw, !visibleRect.isEmpty, !isHiddenOrHasHiddenAncestor {
            ConsoleBenchmark.awaitingLogDraw = false
            ConsoleTrace.event("FirstLogDraw")
        }
        #endif
        header?.draw(in: NSRect(x: 5, y: 3, width: max(0, badge.frame.minX-5), height: 16))
    }

    func select(_ event: NSEvent, focusViewport: Bool = true) {
        if focusViewport { window?.makeFirstResponder(enclosingScrollView?.documentView) }
        guard let value else { return }
        value.store.selectLogEntry(value.entry.sequence,
            isCommandPressed: event.modifierFlags.contains(.command),
            isShiftPressed: event.modifierFlags.contains(.shift))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if value?.isExpanded == true {
            super.mouseDown(with: event)
            return
        }
        let modifiers = event.modifierFlags.intersection([.command, .shift])
        if !modifiers.isEmpty {
            (enclosingScrollView as? PagedLogView)?.clearTextSelection()
            select(event)
            return
        }
        if event.clickCount >= 2 {
            let canvasPoint = superview?.convert(event.locationInWindow, from: nil) ?? .zero
            (enclosingScrollView as? PagedLogView)?.selectWord(atCanvasPoint: canvasPoint, in: self)
            return
        }
        (enclosingScrollView as? PagedLogView)?.beginDragSelection(with: event, in: self)
    }

    override func mouseDragged(with event: NSEvent) {
        if value?.isExpanded == true {
            super.mouseDragged(with: event)
            return
        }
        (enclosingScrollView as? PagedLogView)?.continueDragSelection(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if value?.isExpanded == true {
            super.mouseUp(with: event)
            return
        }
        (enclosingScrollView as? PagedLogView)?.endDragSelection(with: event)
    }

    @objc private func expand(_ sender: NSButton) {
        guard let value else { return }
        value.store.openOrToggleStructuredLogEntry(value.entry.sequence, mode: sender === sql ? .embeddedSQL : .primary)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        addLogActions(to: menu)
        return menu.items.isEmpty ? nil : menu
    }

    func addLogActions(to menu: NSMenu) {
        guard let row = value else { return }
        let entry = row.entry, store = row.store
        if !menu.items.isEmpty, menu.items.last?.isSeparatorItem == false {
            menu.addItem(.separator())
        }
        menu.addItem(RowMenuItem("Copy") {
            store.copyPrimaryLogs(rowOverride: entry)
        })
        if let info {
            let formattedTitle = info.primaryKind == .json ? "Copy Formatted JSON" : "Copy Formatted SQL"
            menu.addItem(RowMenuItem(formattedTitle) {
                let cache = store.logDecorations
                store.copyPrepared {
                    guard let result = try? await cache.prepare(entry, expanded: true) else { return nil }
                    if info.primaryKind == .json {
                        return result.nested?.formatted ?? result.parsed?.formattedPayload
                    }
                    return result.parsed?.formattedPayload
                }
            })
        }
        let override = store.selectedLogEntryIDs.contains(entry.sequence) ? nil : entry.sequence
        let count = store.selectedLogEntryIDs.count
        let notesTitle = override == nil && count > 1 ? "Send \(count) Selected to Notes" : "Send to Notes"
        menu.addItem(.separator())
        menu.addItem(RowMenuItem(notesTitle) { store.sendLogEntriesToNotes(entrySequenceOverride: override) })
        menu.addItem(RowMenuItem("Send with Context (±5 lines)") {
            store.sendLogEntryWithContextToNotes(entrySequence: entry.sequence)
        })
        let submenu = NSMenu()
        submenu.addItem(RowMenuItem("Copy for AI") { store.exportDisplayedLogs(entrySequenceOverride: override) })
        for agent in store.installedAICLIs {
            submenu.addItem(RowMenuItem("Open in \(agent.cli.displayName)") {
                store.exportDisplayedLogs(agent: agent, entrySequenceOverride: override)
            })
        }
        menu.addItem(withTitle: "Send to AI...", action: nil, keyEquivalent: "").submenu = submenu
    }
}
