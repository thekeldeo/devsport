import AppKit
import DevBarCore

final class NoteTextView: NSTextView {
    let folding = NoteFolding()
    #if CONSOLE_BENCHMARK
    var drawCount = 0
    override func draw(_ dirtyRect: NSRect) {
        drawCount += 1
        super.draw(dirtyRect)
    }
    #endif

    override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, !folding.hidden.isEmpty,
              let source = textStorage?.mutableString else {
            return super.writeSelection(to: pasteboard, type: type)
        }
        let selected = selectedRanges.map { source.substring(with: $0.rangeValue) }.joined(separator: "\n")
        return pasteboard.setString(selected, forType: .string)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command, .option] {
            switch event.charactersIgnoringModifiers {
            case "[": folding.collapse(at: selectedRange().location); return true
            case "]": folding.expand(at: selectedRange().location); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func scrollRangeToVisible(_ range: NSRange) {
        if range.length > 0 && range.length < textStorage?.length ?? 0 { folding.reveal(range) }
        super.scrollRangeToVisible(range)
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        folding.reveal(affectedCharRange)
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }
}

/// Only the glyphs change. Native find, clipboard and undo keep using the
/// original storage, including text hidden by nested folds.
@MainActor
final class NoteFolding: NSObject, @preconcurrency NSLayoutManagerDelegate {
    private weak var text: NoteTextView?
    private weak var highlighting: NoteHighlighting?
    private(set) var hidden: [NSRange] = []
    private var ruler: NoteRuler?

    func install(_ text: NoteTextView, _ scroll: NSScrollView, _ highlighting: NoteHighlighting) {
        self.text = text
        self.highlighting = highlighting
        text.layoutManager?.delegate = self
        let ruler = NoteRuler(scrollView: scroll, orientation: .verticalRuler)
        ruler.clientView = text
        ruler.ruleThickness = 64
        ruler.folding = self
        self.ruler = ruler
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        ruler.updateLines()
        highlighting.onChange = { [weak ruler] in ruler?.needsDisplay = true }
        highlighting.onEdit = { [weak self] range, delta in
            guard let self else { return }
            let old = NSRange(location: range.location, length: range.length - delta)
            hidden = hidden.compactMap { item in
                if NSMaxRange(item) < old.location { return item }
                if item.location > NSMaxRange(old) { return NSRange(location: item.location + delta, length: item.length) }
                return nil
            }
            self.ruler?.updateLines()
        }
    }

    func candidate(at location: Int) -> NSRange? {
        guard let source = text?.textStorage?.mutableString, location <= source.length else { return nil }
        let line = source.lineRange(for: NSRange(location: location, length: 0))
        let regions = highlighting?.folds.map(\.range) ?? []
        return regions.filter { !hidden.contains($0) && NSLocationInRange(location, $0) }.min { $0.length < $1.length }
            ?? regions.first { !hidden.contains($0) && NSLocationInRange(max(0, $0.location - 1), line) }
    }

    func collapse(at location: Int) {
        guard let range = candidate(at: location) else { return }
        hidden.append(range)
        hidden.sort { $0.location < $1.location }
        if let text, NSLocationInRange(text.selectedRange().location, range) {
            text.setSelectedRange(NSRange(location: range.location, length: 0))
        }
        invalidate(range)
    }

    func closed(at location: Int) -> NSRange? {
        guard let source = text?.textStorage?.mutableString, location <= source.length else { return nil }
        let line = source.lineRange(for: NSRange(location: location, length: 0))
        return hidden.first { NSLocationInRange(max(0, $0.location - 1), line) || NSLocationInRange(location, $0) }
    }

    func expand(at location: Int) {
        guard let range = closed(at: location) else { return }
        hidden.removeAll { $0 == range }
        invalidate(range)
    }

    func reveal(_ selection: NSRange) {
        let affected = hidden.filter { NSMaxRange($0) >= selection.location && $0.location <= NSMaxRange(selection) }
        guard !affected.isEmpty else { return }
        hidden.removeAll { affected.contains($0) }
        for range in affected { invalidate(range) }
    }

    private func invalidate(_ range: NSRange) {
        text?.layoutManager?.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
        text?.layoutManager?.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        text?.needsDisplay = true
        ruler?.needsDisplay = true
    }

    func layoutManager(_ manager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes indexes: UnsafePointer<Int>, font: NSFont, forGlyphRange range: NSRange) -> Int {
        guard !hidden.isEmpty, range.length > 0 else { return 0 }
        var properties = Array(UnsafeBufferPointer(start: props, count: range.length))
        var rendered = Array(UnsafeBufferPointer(start: glyphs, count: range.length))
        var dots: UniChar = 0x2026
        var mark: CGGlyph = 0
        CTFontGetGlyphsForCharacters(font, &dots, &mark, 1)
        for i in 0..<range.length {
            guard let block = hidden.first(where: { NSLocationInRange(indexes[i], $0) }) else { continue }
            if indexes[i] == block.location {
                properties[i] = []
                rendered[i] = mark
            } else {
                properties[i] = .null
            }
        }
        manager.setGlyphs(rendered, properties: properties, characterIndexes: indexes, font: font, forGlyphRange: range)
        return range.length
    }

    func layoutManager(_ manager: NSLayoutManager, shouldSetLineFragmentRect rect: UnsafeMutablePointer<NSRect>,
                       lineFragmentUsedRect used: UnsafeMutablePointer<NSRect>, baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in container: NSTextContainer, forGlyphRange range: NSRange) -> Bool {
        guard !hidden.isEmpty, range.length > 0 else { return false }
        let chars = manager.characterRange(forGlyphRange: range, actualGlyphRange: nil)
        guard hidden.contains(where: { chars.location > $0.location && NSMaxRange(chars) <= NSMaxRange($0) }) else { return false }
        rect.pointee.size.height = 0
        used.pointee.size.height = 0
        baselineOffset.pointee = 0
        return true
    }
}

private final class NoteRuler: NSRulerView {
    weak var folding: NoteFolding?
    private var hits: [(NSRect, Int)] = []
    private var starts = [0]
    private var job: Task<Void, Never>?

    func updateLines() {
        job?.cancel()
        job = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled, let source = (self?.clientView as? NSTextView)?.string else { return }
            let positions = await Task.detached(priority: .utility) {
                var result = [0]
                for (index, unit) in source.utf16.enumerated() where unit == 10 { result.append(index + 1) }
                return result
            }.value
            guard !Task.isCancelled else { return }
            self?.starts = positions
            self?.needsDisplay = true
        }
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let text = clientView as? NSTextView, let layout = text.layoutManager,
              let container = text.textContainer, let source = text.textStorage?.mutableString else { return }
        hits.removeAll()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let visible = layout.glyphRange(forBoundingRect: text.visibleRect, in: container)
        layout.enumerateLineFragments(forGlyphRange: visible) { [self] line, _, _, glyphs, _ in
            guard glyphs.length > 0, line.height > 0 else { return }
            let location = layout.characterIndexForGlyph(at: glyphs.location)
            guard location == 0 || source.character(at: location - 1) == 10 else { return }
            var lo = 0, hi = starts.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if starts[mid] <= location { lo = mid + 1 } else { hi = mid }
            }
            let y = convert(NSPoint(x: 0, y: text.textContainerOrigin.y + line.minY), from: text).y
            let label = String(lo) as NSString
            label.draw(at: NSPoint(x: 44 - label.size(withAttributes: attrs).width, y: y), withAttributes: attrs)
            let closed = folding?.closed(at: location) != nil
            if closed || folding?.candidate(at: location) != nil {
                (closed ? "▸" : "▾").draw(at: NSPoint(x: 50, y: y), withAttributes: attrs)
                hits.append((NSRect(x: 45, y: y, width: 19, height: line.height), location))
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let (_, location) = hits.first(where: { $0.0.contains(p) }) else { return }
        if folding?.closed(at: location) != nil { folding?.expand(at: location) }
        else { folding?.collapse(at: location) }
    }
}
