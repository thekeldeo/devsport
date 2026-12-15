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

private final class MessageFieldEditor: NSTextView {
    weak var messageField: MessageField?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if messageField?.selectRow(with: event) == true { return }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let textMenu = super.menu(for: event)
        guard let row = messageField?.superview as? NativeLogCell else { return textMenu }
        let menu = textMenu ?? NSMenu()
        row.addLogActions(to: menu)
        return menu
    }
}

private final class MessageCell: NSTextFieldCell {
    private lazy var editor: MessageFieldEditor = {
        let editor = MessageFieldEditor(frame: .zero)
        editor.isFieldEditor = true
        return editor
    }()

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        editor.messageField = controlView as? MessageField
        return editor
    }
}

private final class MessageField: NSTextField {
    override class var cellClass: AnyClass? {
        get { MessageCell.self }
        set {}
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if selectRow(with: event) { return }
        super.mouseDown(with: event)
    }

    // Let AppKit handle text selection on ordinary clicks. Modifier clicks extend the row selection.
    func selectRow(with event: NSEvent) -> Bool {
        let extendingRows = !event.modifierFlags.intersection([.command, .shift]).isEmpty
        (superview as? NativeLogCell)?.select(event, focusViewport: extendingRows)
        return extendingRows
    }

    override func menu(for event: NSEvent) -> NSMenu? { superview?.menu(for: event) }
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
    private let message = MessageField(wrappingLabelWithString: "")
    private let badge = NSButton(title: "", target: nil, action: nil)
    private let sql = NSButton(title: "SQL", target: nil, action: nil)
    private var header: NSAttributedString?
    private var headerWidth: CGFloat = 0
    private var displayText: String = ""
    private var hosted: NSHostingView<ConsoleLogRowView>?
    private var value: ConsoleLogRowView?
    private var pending: Task<Void, Never>?
    private var info: StructuredLogBadgeInfo?
    private var height: CGFloat = 0
    private var width: CGFloat = 0
    private var messageX: CGFloat = 0
    var refresh: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        message.font = Self.messageFont
        message.isSelectable = true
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
        endMessageSelection()
        pending?.cancel()
        value = nil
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
        if changesEntry || row.isExpanded { endMessageSelection() }
        value = row
        if row.isExpanded {
            pending?.cancel()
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
        // Updating selection alone must not replace the field's text and unset its selected range.
        if changesMessage {
            pending?.cancel()
            info = nil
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
            message.stringValue = collapsedText
            message.textColor = NSColor(entry.severity >= .error ? consoleSeverityColor(entry.severity) : .primary)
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
                        let text = NSMutableAttributedString(attributedString: self.message.attributedStringValue)
                        for (i, range) in ranges.enumerated() {
                            text.addAttribute(.backgroundColor, value: NSColor(i == active ?
                                LogSearchHighlighter.defaultActiveBackground : LogSearchHighlighter.defaultMatchBackground), range: range)
                        }
                        self.message.attributedStringValue = text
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

    private func endMessageSelection() {
        if message.currentEditor() != nil {
            window?.makeFirstResponder(enclosingScrollView?.documentView)
        }
    }

    func select(_ event: NSEvent, focusViewport: Bool = true) {
        if focusViewport { window?.makeFirstResponder(enclosingScrollView?.documentView) }
        guard let value else { return }
        value.store.selectLogEntry(value.entry.sequence,
            isCommandPressed: event.modifierFlags.contains(.command),
            isShiftPressed: event.modifierFlags.contains(.shift))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { select(event) }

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
        menu.addItem(RowMenuItem("Copy Message") { copyStringToPasteboard(entry.message) })
        menu.addItem(RowMenuItem("Copy Full Line") { copyStringToPasteboard(store.formattedSingleLogLine(entry)) })
        if let info {
            func add(_ title: String, _ extract: @escaping @Sendable (LogDecoration) -> String?) {
                menu.addItem(RowMenuItem(title) {
                    let cache = store.logDecorations
                    store.copyPrepared {
                        guard let result = try? await cache.prepare(entry, expanded: true) else { return nil }
                        return extract(result)
                    }
                })
            }
            add("Copy Formatted \(info.primaryKind.pillLabel)") { $0.parsed?.formattedPayload }
            add("Copy Raw \(info.primaryKind.pillLabel)") { $0.parsed?.rawPayload }
            if info.hasEmbeddedJSON { add("Copy JSON (Formatted Strings)") { $0.nested?.formatted } }
            if info.hasEmbeddedSQL { add("Copy Formatted SQL") { $0.parsed?.embeddedSQLFields.first?.formattedPayload } }
        }
        if !store.selectedLogEntryIDs.isEmpty {
            menu.addItem(RowMenuItem("Copy Selected") { store.copyDisplayedLogs(.selected) })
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
