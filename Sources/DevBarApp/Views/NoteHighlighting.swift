import AppKit
import DevBarCore

/// Work on a bounded section around the viewport. Offscreen edits are
/// picked up when the user next scrolls there. Each editor has its own jobs.
@MainActor
final class NoteHighlighting: NSObject, @preconcurrency NSTextStorageDelegate {
    #if CONSOLE_BENCHMARK
    static var completed = false
    #endif
    private weak var text: NSTextView?
    private var pending: Task<Void, Never>?
    private var analysis: Task<NoteSyntax, Never>?
    private var generation = 0
    private var painted = NSRange()
    private var dirty = NSRange()
    private(set) var folds = [NoteSyntax.Fold]()
    var onChange: (() -> Void)?
    var onEdit: ((NSRange, Int) -> Void)?

    func install(on text: NSTextView, in scroll: NSScrollView) {
        self.text = text
        text.textStorage?.delegate = self
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        refresh()
    }

    @objc private func scrolled() { refresh() }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        #if CONSOLE_BENCHMARK
        Self.completed = false
        #endif
        dirty = editedRange
        folds.removeAll(keepingCapacity: true)
        onEdit?(editedRange, delta)
        refresh()
    }

    func refresh() {
        generation &+= 1
        pending?.cancel()
        analysis?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(85))
            guard !Task.isCancelled, let self, let text, text.window != nil, !text.hasMarkedText(),
                  let storage = text.textStorage, let layout = text.layoutManager,
                  let container = text.textContainer else { return }
            let version = generation
            let glyphs = layout.glyphRange(forBoundingRect: text.visibleRect, in: container)
            let visible = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let source = storage.mutableString
            let start = min(source.length, visible.location)
            let end = min(source.length, NSMaxRange(visible))
            // Extend to complete lines on both sides for balanced delimiters.
            let lower = max(0, start - 8192)
            let upper = min(source.length, end + 8192)
            let window = source.lineRange(for: NSRange(location: lower, length: upper - lower))
            let target = source.lineRange(for: NSRange(location: max(0, start - 512),
                length: min(source.length, end + 512) - max(0, start - 512)))
            if dirty == NSRange(), NSIntersectionRange(painted, visible) == visible, !folds.isEmpty { return }
            guard generation == version else { return }
            if window.length > NoteSyntax.limit {
                layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: target)
                folds = []
                onChange?()
                return
            }
            let snippet = source.substring(with: window)
            let worker = Task.detached(priority: .utility) { NoteSyntax(snippet, offset: window.location) }
            analysis = worker
            let result = await worker.value
            guard generation == version, !Task.isCancelled, !text.hasMarkedText(), text.window != nil else { return }
            layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: target)
            for (i, token) in result.tokens.enumerated() where NSIntersectionRange(token.range, target).length > 0 {
                if i % 200 == 0 {
                    await Task.yield()
                    guard generation == version, !Task.isCancelled, !text.hasMarkedText() else { return }
                }
                layout.addTemporaryAttribute(.foregroundColor, value: Self.color(token.style), forCharacterRange: token.range)
            }
            painted = target
            dirty = NSRange()
            folds = result.folds
            #if CONSOLE_BENCHMARK
            Self.completed = true
            #endif
            onChange?()
        }
    }

    private static func color(_ style: NoteSyntax.Style) -> NSColor {
        switch style {
        case .key: .systemBlue
        case .literal: .systemGreen
        case .number: .systemOrange
        case .keyword: .systemPurple
        case .method: .systemTeal
        case .queryOperator: .systemPink
        case .error: .systemRed
        case .location: .systemIndigo
        case .comment: .secondaryLabelColor
        }
    }
}
