import AppKit
import SwiftUI
import DevBarCore

/// Keep one native text system alive across Logs tab visits.
@MainActor
final class NoteEditorSession: ObservableObject {
    @Published var showDetails = false
    @Published var confirmClear = false
    private var active: NoteEditor?

    func editor(in documents: NoteDocuments) -> NoteEditor {
        if let active { return active }
        let editor = NoteEditor(documents)
        active = editor
        return editor
    }

    func close(in documents: NoteDocuments) {
        documents.detach()
        active = nil
    }
}

struct NotesView: View {
    let documents: NoteDocuments
    @ObservedObject var session: NoteEditorSession
    let copyMarkdown: () -> Void
    let export: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button("Find", systemImage: "magnifyingglass") {
                    session.editor(in: documents).find()
                }
                .keyboardShortcut("f")
                Spacer()
                if documents.saveFailed {
                    Button("Save failed. Retry") { documents.flush() }
                }
                Button("Copy for AI", systemImage: "doc.on.clipboard") {
                    export()
                }
                .disabled(!documents.hasText)
                .pointingHandOnHover(documents.hasText)
                .help("Copy Notes and service context for AI")
                Menu("More", systemImage: "ellipsis.circle") {
                    Button("Copy as Markdown", action: copyMarkdown)
                    Button("Export to AI…", action: export)
                    if !documents.entries.isEmpty {
                        Button("Saved Details") { session.showDetails = true }
                    }
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .fixedSize()
                .popover(isPresented: $session.showDetails) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(documents.entries) { entry in
                                if let title = entry.title { Text(title).bold() }
                                if !entry.tags.isEmpty { Text(entry.tags.joined(separator: ", ")) }
                                if !entry.annotation.isEmpty { Text(entry.annotation) }
                                if !entry.contextLines.isEmpty {
                                    Text(entry.contextLines.map(\.message).joined(separator: "\n"))
                                        .font(.body.monospaced())
                                }
                            }
                        }
                        .textSelection(.enabled)
                        .padding()
                    }
                    .frame(width: 320, height: 220)
                }
                Button("Clear All", systemImage: "trash", role: .destructive) {
                    session.confirmClear = true
                }
                .labelStyle(.titleAndIcon)
                .confirmationDialog("Clear all Notes text and saved details?", isPresented: $session.confirmClear) {
                    Button("Clear All", role: .destructive) { documents.clearAll() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This cannot be undone. Logs will stay intact.")
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            Divider()
            EditorHost(session: session, documents: documents)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct EditorHost: NSViewRepresentable {
    let session: NoteEditorSession
    let documents: NoteDocuments

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ host: NSView, context: Context) {
        let editor = session.editor(in: documents)
        if editor.scroll.superview !== host {
            Self.removeEditor(from: host)
            editor.scroll.frame = host.bounds
            editor.scroll.autoresizingMask = [.width, .height]
            host.addSubview(editor.scroll)
        } else if editor.scroll.frame != host.bounds {
            editor.scroll.frame = host.bounds
        }
        editor.scroll.syncDocumentWidth()
    }

    static func dismantleNSView(_ host: NSView, coordinator: Void) {
        removeEditor(from: host)
    }

    private static func removeEditor(from host: NSView) {
        guard let scroll = host.subviews.first as? NoteScrollView else { return }
        scroll.savedPosition = NSPoint(x: 0, y: scroll.contentView.bounds.origin.y)
        scroll.removeFromSuperview()
    }
}

final class NoteScrollView: NSScrollView {
    var savedPosition = NSPoint.zero
    weak var highlighting: NoteHighlighting?

    override func layout() {
        super.layout()
        syncDocumentWidth()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        syncDocumentWidth()
        DispatchQueue.main.async { [weak self] in
            guard let self, let window, let text = documentView as? NSTextView else { return }
            self.syncDocumentWidth()
            window.makeFirstResponder(text)
            highlighting?.refresh()
            let targetOrigin = NSPoint(x: 0, y: max(0, savedPosition.y))
            savedPosition = targetOrigin
            contentView.scroll(to: targetOrigin)
            reflectScrolledClipView(contentView)
        }
    }

    func syncDocumentWidth() {
        guard let text = documentView as? NSTextView else { return }
        let targetWidth = contentSize.width
        guard targetWidth > 20 else { return }
        let containerWidth = max(40, targetWidth - text.textContainerInset.width * 2)
        var didChangeWidth = false
        if abs(text.frame.width - targetWidth) > 0.5 {
            text.setFrameSize(NSSize(width: targetWidth, height: max(text.frame.height, contentSize.height)))
            didChangeWidth = true
        }
        if let container = text.textContainer {
            let desired = NSSize(width: containerWidth, height: CGFloat.greatestFiniteMagnitude)
            if abs(container.containerSize.width - desired.width) > 0.5 {
                container.containerSize = desired
                didChangeWidth = true
            }
            if didChangeWidth {
                text.layoutManager?.ensureLayout(for: container)
            }
        }
        if abs(contentView.bounds.origin.x) > 0.5 {
            contentView.scroll(to: NSPoint(x: 0, y: contentView.bounds.origin.y))
            reflectScrolledClipView(contentView)
        }
    }
}

@MainActor
final class NoteEditor: NSObject, NSTextViewDelegate {
    let scroll = NoteScrollView()
    let text = NoteTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
    let history = UndoManager()
    let highlighting = NoteHighlighting()
    private weak var documents: NoteDocuments?

    init(_ documents: NoteDocuments) {
        self.documents = documents
        super.init()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        text.isRichText = false
        text.importsGraphics = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.isGrammarCheckingEnabled = false
        text.isAutomaticLinkDetectionEnabled = false
        text.isAutomaticDataDetectionEnabled = false
        text.usesFindBar = true
        text.isIncrementalSearchingEnabled = true
        text.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        text.textContainerInset = NSSize(width: 8, height: 10)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.minSize = NSSize(width: 0, height: 0)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.textContainer?.containerSize = NSSize(
            width: max(40, text.frame.width - text.textContainerInset.width * 2),
            height: CGFloat.greatestFiniteMagnitude
        )
        text.textContainer?.widthTracksTextView = true
        text.layoutManager?.allowsNonContiguousLayout = true
        text.string = documents.text
        text.delegate = self
        text.allowsUndo = true
        text.setAccessibilityLabel("Note text")
        scroll.documentView = text
        scroll.highlighting = highlighting
        highlighting.install(on: text, in: scroll)
        text.folding.install(text, scroll, highlighting)
        documents.attach(read: { [text] in text.string }) { [weak self] content in
            guard let self else { return }
            if content.isEmpty {
                text.string = ""
                history.removeAllActions()
                scroll.savedPosition = .zero
            } else {
                let end = text.string.utf16.count
                text.insertText((content as NSString).substring(from: end),
                                replacementRange: NSRange(location: end, length: 0))
                scroll.syncDocumentWidth()
                let y = max(0, scroll.contentView.bounds.origin.y)
                scroll.savedPosition = NSPoint(x: 0, y: y)
                if scroll.contentView.bounds.origin.x != 0 {
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
            }
        }
    }

    func textDidChange(_ notification: Notification) {
        documents?.changed()
    }

    func undoManager(for view: NSTextView) -> UndoManager? { history }

    func find() {
        text.window?.makeFirstResponder(text)
        let action = NSMenuItem()
        action.tag = NSTextFinder.Action.showFindInterface.rawValue
        text.performTextFinderAction(action)
    }
}
