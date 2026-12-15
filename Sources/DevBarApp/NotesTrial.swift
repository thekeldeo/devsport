#if CONSOLE_BENCHMARK
import AppKit
import DevBarCore

extension ConsoleBenchmark {
    static var layouts = 0

    static func checkFolds(_ store: RuntimeStore, _ window: NSWindow) async {
        let source = """
        {"data": [
          {"id": 1},
          {"id": 2}
        ]}
        SELECT * FROM (SELECT id FROM users)
        WHERE id = 2;
        User.find({ age: { $gt: 18 } }).populate("team")
        prisma.user.findMany({ where: { active: true } })
        User.findAll({ where: { active: true } })
        repo.findBy({ active: true })
        TypeError: invalid id
            at read (api.js:12:3)
            at main (app.js:3:1)
        """
        store.documents.clearAll()
        try? await Task.sleep(for: .milliseconds(300))
        let text = window.firstResponder as! NoteTextView
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.declareTypes([.string], owner: nil)
        defer { pasteboard.releaseGlobally() }
        precondition(pasteboard.setString(source, forType: .string))
        precondition(text.readSelection(from: pasteboard, type: .string))
        try? await Task.sleep(for: .milliseconds(350))
        precondition(text.string == source)
        pasteboard.declareTypes([.string], owner: nil)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        for key in ["[", "]"] {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option],
                                        timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                        characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0)!
            precondition(text.performKeyEquivalent(with: event))
            precondition(text.folding.hidden.isEmpty == (key == "]"))
        }
        let regions = NoteSyntax(source).folds
        let layout = text.layoutManager!
        let container = text.textContainer!
        for fold in regions.reversed() {
            text.folding.collapse(at: fold.range.location)
        }
        precondition(text.folding.hidden.count == regions.count)
        layout.ensureLayout(for: container)
        text.selectAll(nil)
        precondition(text.writeSelection(to: pasteboard, type: .string))
        precondition(pasteboard.string(forType: .string) == source)
        let collapsedHeight = layout.usedRect(for: container).height
        precondition(!text.folding.hidden.isEmpty)
        for fold in regions {
            text.scrollRangeToVisible(NSRange(location: fold.range.location, length: 1))
        }
        precondition(text.folding.hidden.isEmpty)
        layout.ensureLayout(for: container)
        let expandedHeight = layout.usedRect(for: container).height
        print("folds", regions.count, "heights", collapsedHeight, expandedHeight)
        fflush(nil)
        precondition(collapsedHeight < expandedHeight)
        for fold in regions {
            text.folding.collapse(at: fold.range.location)
            precondition(!text.folding.hidden.isEmpty)
            text.breakUndoCoalescing()
            text.undoManager!.removeAllActions()
            text.setSelectedRange(NSRange(location: fold.range.location, length: 0))
            text.insertText("x", replacementRange: text.selectedRange())
            precondition(text.folding.hidden.isEmpty)
            try? await Task.sleep(for: .milliseconds(40))
            text.undoManager!.undo()
            precondition(text.string == source)
            try? await Task.sleep(for: .milliseconds(150))
        }
        store.documents.clearAll()
        print("Nested folds, clipboard, reveal, boundary edits and undo passed")
    }

    static func notesTrial(_ store: RuntimeStore, _ window: NSWindow, _ busy: Bool) async {
        try? await Task.sleep(for: .milliseconds(500))
        store.consoleDetailTab = .notes
        try? await Task.sleep(for: .milliseconds(500))
        func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap { all($0) } }
        let views = all(window.contentView!)
        guard let editor = views.compactMap({ $0 as? NSTextView }).first(where: { $0.isEditable && $0.frame.width > 350 }) else { fatalError("missing editor") }
        window.makeFirstResponder(editor)
        if CommandLine.arguments.contains("check") {
            let source = String(repeating: "SELECT '🙂';\n", count: 200)
            precondition(editor.string.isEmpty)
            editor.insertText(source, replacementRange: editor.selectedRange())
            try? await Task.sleep(for: .milliseconds(200))
            precondition(editor.string == source)
            editor.setSelectedRange(NSRange(location: 300, length: 3))
            editor.scrollRangeToVisible(editor.selectedRange())
            try? await Task.sleep(for: .milliseconds(350))
            let offset = editor.enclosingScrollView!.contentView.bounds.minY
            store.consoleDetailTab = .logs
            try? await Task.sleep(for: .milliseconds(200))
            store.consoleDetailTab = .notes
            try? await Task.sleep(for: .milliseconds(200))
            precondition(window.firstResponder === editor)
            precondition(editor.selectedRange().location == 300)
            precondition(abs(editor.enclosingScrollView!.contentView.bounds.minY - offset) < 2)
            editor.undoManager!.undo()
            precondition(editor.string.isEmpty)
            editor.undoManager!.redo()
            precondition(editor.string == source)
            precondition(store.buildAINotesExportContext().notes.first?.message == source)
            store.consoleDetailTab = .logs
            let firstEntry = store.displayedLogEntries.first!
            store.sendLogEntriesToNotes(entrySequenceOverride: firstEntry.sequence)
            try? await Task.sleep(for: .milliseconds(300))
            precondition(editor.string == source + "\n\n" + store.formatLogEntryForNotes(firstEntry))
            store.documents.clearAll()
            precondition(editor.string.isEmpty && editor.undoManager?.canUndo == false)
            let otherEditor = editor
            for _ in 0..<12 {
                otherEditor.insertText("SELECT 'old';", replacementRange: NSRange(location: 0, length: otherEditor.string.utf16.count))
            }
            otherEditor.insertText("{\"key\":22}", replacementRange: NSRange(location: 0, length: otherEditor.string.utf16.count))
            otherEditor.setSelectedRange(NSRange(location: 4, length: 0))
            try? await Task.sleep(for: .milliseconds(300))
            let color = otherEditor.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: 1, effectiveRange: nil) as? NSColor
            precondition(color == .systemBlue && otherEditor.selectedRange().location == 4)
            otherEditor.setMarkedText("vi", selectedRange: NSRange(location: 2, length: 0), replacementRange: otherEditor.selectedRange())
            try? await Task.sleep(for: .milliseconds(200))
            precondition(otherEditor.hasMarkedText())
            otherEditor.unmarkText()
            otherEditor.insertText("late", replacementRange: otherEditor.selectedRange())
            let edited = editor.string
            store.consoleDetailTab = .logs
            try? await Task.sleep(for: .milliseconds(150))
            store.consoleDetailTab = .notes
            try? await Task.sleep(for: .milliseconds(300))
            precondition(editor.string == edited && window.firstResponder === editor)
            print("Append, Clear All, rapid edits, marked text and selection passed")
            await checkFolds(store, window)
            let find = NSMenuItem()
            find.tag = NSTextFinder.Action.showFindInterface.rawValue
            editor.performTextFinderAction(find)
            try? await Task.sleep(for: .milliseconds(300))
            precondition(editor.enclosingScrollView!.isFindBarVisible)
            store.consoleDetailTab = .logs
            store.isLogTailPaused = true
            try? await Task.sleep(for: .milliseconds(300))
            let log = all(window.contentView!).compactMap { $0 as? PagedLogView }.first!
            let anchor = log.anchor
            store.consoleDetailTab = .notes
            try? await Task.sleep(for: .milliseconds(300))
            layouts = 0
            for i in 0..<10 {
                await store.supervisor.benchmarkChunk("check-\(i)\n")
                try? await Task.sleep(for: .milliseconds(50))
            }
            try? await Task.sleep(for: .milliseconds(300))
            precondition(layouts == 0, "Hidden viewport was laid out")
            store.consoleDetailTab = .logs
            try? await Task.sleep(for: .milliseconds(300))
            precondition(log.window === window && log.anchor.id == anchor.id)
            store.isLogTailPaused = false
            try? await Task.sleep(for: .milliseconds(300))
            precondition(store.displayedLogEntries.suffix(10).map(\.message) == (0..<10).map { "check-\($0)" })
            print("Log pause, anchor, resume and ordering checks passed")
            print("Native edit, tab switch, scroll, undo, redo, find and export checks passed")
            return
        }
        let supervisor = store.supervisor
        if busy {
            Task.detached {
                while !Task.isCancelled {
                    await supervisor.benchmarkChunk("live 1\nlive 2\nlive 3\nlive 4\n")
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
        }
        layouts = 0
        let start = store.logSession.entryCount
        let line = "{\"id\":1}\nSELECT a FROM users;\nUser.find({})\nError: example\n    at app.js:4\n"
        let paste = String(String(repeating: line, count: 1048576 / line.count + 1).prefix(1048576))
        var samples = [Double]()
        for i in 0...100 {
            let t = ProcessInfo.processInfo.systemUptime
            editor.insertText(i == 0 ? paste : "x", replacementRange: editor.selectedRange())
            await Task.yield()
            window.displayIfNeeded()
            samples.append((ProcessInfo.processInfo.systemUptime - t) * 1000)
            if i == 0 {
                print("analysis completed before first display", NoteHighlighting.completed)
            }
            if i % 10 == 0 { print(i, samples.last!, editor.string.count); fflush(nil) }
            try? await Task.sleep(for: .milliseconds(30))
        }
        window.makeFirstResponder(nil)
        try? await Task.sleep(for: .milliseconds(800))
        let notes = editor as! NoteTextView
        let count = notes.drawCount
        try? await Task.sleep(for: .seconds(1))
        print("quiescent draws", notes.drawCount - count)
        print("stored",store.documents.snapshot.last?.message.count ?? -1, "busy", busy, "paste", samples[0], "p95", samples.dropFirst().sorted()[94], "layouts", layouts, "entries", store.logSession.entryCount - start)
    }
}
#endif
