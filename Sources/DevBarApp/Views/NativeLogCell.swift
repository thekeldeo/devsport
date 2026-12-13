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

private final class MessageField: NSTextField {
    override func mouseDown(with event: NSEvent) {
        (superview as? NativeLogCell)?.select(event)
        if !event.modifierFlags.contains(.command) && !event.modifierFlags.contains(.shift) {
            super.mouseDown(with: event)
        }
    }
    override func menu(for event: NSEvent) -> NSMenu? { superview?.menu(for: event) }
}

final class NativeLogCell: NSView {
    override var isFlipped: Bool { true }
    private let message = MessageField(wrappingLabelWithString: "")
    private let badge = NSButton(title: "", target: nil, action: nil)
    private let sql = NSButton(title: "SQL", target: nil, action: nil)
    private var header: NSAttributedString?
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
        message.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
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
        let changed = value != row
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
        if changed {
            pending?.cancel()
            info = nil
            let title = NSMutableAttributedString()
            func append(_ label: String, _ color: Color, _ background: Color? = nil) {
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium),
                    .foregroundColor: NSColor(color)]
                if let background { attrs[.backgroundColor] = NSColor(background) }
                title.append(NSAttributedString(string: label, attributes: attrs))
                title.append(NSAttributedString(string: "  ", attributes: [.font: NSFont.systemFont(ofSize: 10)]))
            }
            append(entry.formattedTimestamp, M3Color.onSurfaceVariant)
            if row.showServiceBadge, let label = entry.serviceLabel {
                let color = consoleServiceToneColor(for: entry.serviceColorIndex ?? 0)
                append(" [\(label)] ", color, color.opacity(0.16))
            }
            let tone = consoleSourceTone(entry.source)
            append(" \(entry.source.shortBadgeLabel) ", tone.onContainer, tone.container)
            append(entry.severity.displayName, consoleSeverityColor(entry.severity))
            if let subsystem = entry.subsystem {
                append("[\(subsystem)\(entry.category.map { ":\($0)" } ?? "")]", M3Color.onSurfaceVariant)
            }
            header = title
            message.stringValue = entry.message
            message.textColor = NSColor(entry.severity >= .error ? consoleSeverityColor(entry.severity) : M3Color.onSurface)
            setAccessibilityLabel(title.string)
            let decorations = row.store.logDecorations
            let query = row.searchQuery
            let active = row.activeMessageMatch
            pending = Task { [weak self] in
                guard let prepared = try? await decorations.prepare(entry, expanded: false), !Task.isCancelled else { return }
                let ranges = query.isEmpty ? [] : await Task.detached(priority: .userInitiated) {
                    LogSearchHighlighter.matchRanges(in: entry.message, query: query).map { NSRange($0, in: entry.message) }
                }.value
                guard !Task.isCancelled, let self, self.value?.entry.sequence == entry.sequence else { return }
                if let badge = prepared.badge {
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
        badge.isHidden = info == nil
        sql.isHidden = info?.hasEmbeddedSQL != true
        let reserved: CGFloat = badge.isHidden ? 0 : (sql.isHidden ? 56 : 104)
        let headerWidth = min(ceil(header?.size().width ?? 0), max(0, width - reserved - 90))
        badge.title = info?.primaryKind.pillLabel ?? ""
        badge.frame = NSRect(x: headerWidth+5, y: 0, width: 52, height: 20)
        sql.frame = NSRect(x: headerWidth+58, y: 0, width: 44, height: 20)
        messageX = 6 + reserved + headerWidth
        let available = max(30, width - messageX - 6)
        height = max(20, measure(entry.message, width: available) + 4)
        message.frame = NSRect(x: messageX, y: 2, width: available, height: height-4)
        needsDisplay = true
        return height
    }

    private func measure(_ text: String, width: CGFloat) -> CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byCharWrapping
        return ceil((text as NSString).boundingRect(with: NSSize(width: max(1,width-6), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font, .paragraphStyle: paragraph]).height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let value, !value.isExpanded else { return }
        if value.isSelected {
            NSColor(M3Color.primaryContainer.opacity(0.45)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        }
        header?.draw(in: NSRect(x: 5, y: 3, width: max(0, badge.frame.minX-5), height: 16))
    }

    func select(_ event: NSEvent) {
        window?.makeFirstResponder(enclosingScrollView?.documentView)
        guard let value else { return }
        value.store.selectLogEntry(value.entry.sequence,
            isCommandPressed: event.modifierFlags.contains(.command),
            isShiftPressed: event.modifierFlags.contains(.shift))
    }
    override func mouseDown(with event: NSEvent) { select(event) }

    @objc private func expand(_ sender: NSButton) {
        guard let value else { return }
        value.store.openOrToggleStructuredLogEntry(value.entry.sequence, mode: sender === sql ? .embeddedSQL : .primary)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let row = value else { return nil }
        let entry = row.entry, store = row.store
        let menu = NSMenu()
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
        let submenu = NSMenu()
        submenu.addItem(RowMenuItem("Copy for AI") { store.exportDisplayedLogs(entrySequenceOverride: override) })
        for agent in store.installedAICLIs {
            submenu.addItem(RowMenuItem("Open in \(agent.cli.displayName)") {
                store.exportDisplayedLogs(agent: agent, entrySequenceOverride: override)
            })
        }
        menu.addItem(withTitle: "Send to AI...", action: nil, keyEquivalent: "").submenu = submenu
        return menu
    }
}
