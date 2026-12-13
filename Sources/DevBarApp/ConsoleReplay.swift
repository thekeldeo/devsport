#if CONSOLE_BENCHMARK
import AppKit
import DevBarCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class ReplayFrames: NSObject {
    let store: RuntimeStore
    let window: NSWindow
    var calibration: NSScrollView?
    var scrolling = false
    var pendingInput = false
    weak var scroll: NSScrollView?

    init(_ store: RuntimeStore, _ window: NSWindow) {
        self.store = store
        self.window = window
    }

    func findScroll(_ view: NSView) -> NSScrollView? {
        if let candidate = view as? NSScrollView, candidate.documentView?.bounds.height ?? 0 > 3000 {
            return candidate
        }
        for child in view.subviews {
            if let result = findScroll(child) { return result }
        }
        return nil
    }

    @objc func frame(_ link: CADisplayLink) {
        if let calibration {
            let clip = calibration.contentView
            clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY + 2))
            calibration.reflectScrolledClipView(clip)
            ConsoleTrace.sample("Calibration", UInt64(clip.bounds.minY))
            return
        }
        if scrolling, let content = window.contentView {
            if scroll == nil { scroll = findScroll(content) }
            if let scroll {
                let clip = scroll.contentView
                clip.scroll(to: NSPoint(x: 0, y: max(0, clip.bounds.minY - 16)))
                scroll.reflectScrolledClipView(clip)
                ConsoleTrace.sample("Scroll", UInt64(max(0, clip.bounds.minY)))
            }
        }
        // Display return is an app-side proxy, not a compositor acknowledgement.
        window.displayIfNeeded()
        if pendingInput && ConsoleBenchmark.fieldHasQuery(window.contentView, query: store.consoleSearchQuery) {
            ConsoleTrace.event("InputDisplay")
            pendingInput = false
        }
        ConsoleTrace.sample("Display", store.logSession.lastSequence ?? 0,
                            Int(ConsoleBenchmark.offset ?? -1))
    }
}

extension ConsoleBenchmark {
    static func drawer(_ store: RuntimeStore, _ window: NSWindow) async {
        let opened = CommandLine.arguments.contains("open")
        if opened {
            window.contentView = NSHostingView(rootView: LogDrawerView(store: store, processID: "fixture-0", onClose: {}))
            window.orderFrontRegardless()
            window.display()
        }
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        for end in stride(from: 500, through: 6500, by: 500) {
            await store.supervisor.benchmarkChunk(((end-500)..<end).map { "line \($0)\n" }.joined())
            try? await Task.sleep(for: .milliseconds(350))
            let buffer = store.supervisedProcesses.first!.logBuffer
            let expected = (max(0,end-2000)..<end).map { "line \($0)" }
            precondition(buffer.lines == expected && buffer.totalAppendedCount == UInt64(end))
            precondition(buffer.retainedIDs.map { buffer[lineID: $0] } == expected)
            if opened {
                let scroll = ReplayFrames(store, window).findScroll(window.contentView!)!
                let gap = scroll.documentView!.bounds.maxY - scroll.documentVisibleRect.maxY
                print("drawer", end, gap)
                fflush(nil)
                precondition(abs(gap) < 12)
            }
        }
        print("drawer CPU ms", Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)-start)/1e6)
    }

    static var configured = 0
    static var heights = 0
    nonisolated static func record(_ id: Int) -> String {
        let extra = id % 20 == 0 ? "SELECT id FROM users" :
            (id % 10 == 0 ? "{\"id\":\(id)}" : "\u{1B}[31mΓ\u{1B}[0m")
        let line = "\(id) match match \(extra)"
        return line + String(repeating: ".", count: 159 - line.utf8.count) + "\n"
    }

    static func injectDelay() { Thread.sleep(forTimeInterval: 0.5) }

    static func replay(_ store: RuntimeStore, _ window: NSWindow, _ show: () -> Void) async {
        let args = CommandLine.arguments
        let sources = Int(args[2])!
        let rate = Int(args[3])!
        let seconds = Int(args[4])!
        let cap = sources == 1 ? 5000 : 10000
        let supervisor = store.supervisor
        let hz = Float(ProcessInfo.processInfo.environment["REPLAY_HZ"] ?? "60")!
        let frames = ReplayFrames(store, window)
        let link = window.displayLink(target: frames, selector: #selector(ReplayFrames.frame))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: hz, maximum: hz, preferred: hz)
        let calibration = NSScrollView(frame: window.contentView!.bounds)
        calibration.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 1120, height: 4000))
        window.contentView = calibration
        window.orderFrontRegardless()
        calibration.contentView.scroll(to: .zero)
        ConsoleTrace.sample("Screen", UInt64(hz), window.screen?.maximumFramesPerSecond ?? 0)
        frames.calibration = calibration
        link.add(to: .main, forMode: .common)
        try? await Task.sleep(for: .seconds(2))
        frames.calibration = nil
        link.isPaused = true
        store.setConsoleWindowOpen(true)
        while store.refreshCount == 0 { try? await Task.sleep(for: .milliseconds(10)) }
        for source in 0..<sources { await supervisor.benchmarkChunk("", source: source) }
        store.selectedConsoleItems = Set((0..<sources).map { .hostProcess(pid: Int32(100000 + $0)) })
        show()
        try? await Task.sleep(for: .milliseconds(500))
        for i in stride(from: 0, to: cap, by: 100) {
            await supervisor.benchmarkChunk((i..<(i+100)).map(record).joined(), source: i/100 % sources)
        }
        try? await Task.sleep(for: .seconds(5))
        precondition(store.logSession.entryCount == cap)
        link.isPaused = false
        let cpuStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        configured = 0
        heights = 0
        ConsoleTrace.event("Replay")
        let clock = ContinuousClock()
        let start = clock.now
        if args.contains("parity") {
            link.isPaused = true
            let root = window.contentView!
            func settle() async {
                try? await Task.sleep(for: .milliseconds(500))
                window.display()
            }
            func capture(_ name: String) {
                guard let directory = ProcessInfo.processInfo.environment["REPLAY_OUTPUT"] else { return }
                let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
                root.cacheDisplay(in: root.bounds, to: rep)
                try! rep.representation(using: .png, properties: [:])!.write(to:
                    URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
            }
            let array = (1...80).map(String.init).joined(separator: ",")
            await supervisor.benchmarkChunk("wrap " + String(repeating: "λ🙂 ", count: 75) + "\n" +
                "payload {\"nested\":[\(array)]}\n" + (0..<4).map(record).joined())
            await settle()
            let end = store.displayedLogRows.last!.sequence
            func select(_ id: UInt64, _ flags: NSEvent.ModifierFlags) {
                if let scroll = frames.findScroll(root) as? PagedLogView {
                    let cells = scroll.documentView!.subviews.compactMap { $0 as? NativeLogCell }
                        .filter { !$0.isHidden }.sorted { $0.frame.minY > $1.frame.minY }
                    let cell = cells[Int(end-id)]
                    let event = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: flags,
                        timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                    precondition(cell.accessibilityLabel()?.isEmpty == false && cell.menu(for: event)!.items.count >= 2)
                    cell.select(event)
                } else {
                    store.selectLogEntry(id, isCommandPressed: flags.contains(.command), isShiftPressed: flags.contains(.shift))
                }
            }
            select(end-3, [])
            select(end-2, .shift)
            select(end, .command)
            await settle()
            precondition(store.selectedLogEntryIDs == [end-3,end-2,end])
            let copy = store.freezeDisplayedLogs().format(.selected)
            precondition(copy.split(separator: "\n").count == 3)
            if let view = frames.findScroll(root) as? PagedLogView {
                let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "c", charactersIgnoringModifiers: "c",
                    isARepeat: false, keyCode: 8)!
                precondition(window.firstResponder === view.documentView)
                precondition(view.performKeyEquivalent(with: key))
                precondition(store.benchmarkCopy == copy)
            }
            let provider = selectedLogProvider(store.freezeDisplayedLogs())
            let data: Data? = await withCheckedContinuation { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier) { data, _ in
                    continuation.resume(returning: data)
                }
            }
            precondition(data == Data(copy.utf8))
            capture("wrapped")
            store.openOrToggleStructuredLogEntry(end-4, mode: .primary)
            await settle()
            precondition(store.currentExpandedStructuredPayloads().count == 1)
            capture("expanded")
            func nestedScroll(_ view: NSView) -> NSScrollView? {
                if let scroll = view as? NSScrollView, scroll.bounds.height <= 245,
                   scroll.documentView?.bounds.height ?? 0 > 600 { return scroll }
                for child in view.subviews {
                    if let inner = nestedScroll(child) { return inner }
                }
                return nil
            }
            let outer = frames.findScroll(root)!
            let inner = nestedScroll(outer)!
            let before = outer.documentVisibleRect.minY
            inner.contentView.scroll(to: NSPoint(x: 0, y: 140))
            inner.reflectScrolledClipView(inner.contentView)
            await settle()
            precondition(abs(inner.documentVisibleRect.minY - 140) <= 2)
            precondition(abs(outer.documentVisibleRect.minY - before) <= 2)
            print("parity checks passed")
            return
        }
        if args.contains("anchors") {
            guard let view = frames.findScroll(window.contentView!) as? PagedLogView else { preconditionFailure() }
            func settle() async {
                try? await Task.sleep(for: .milliseconds(250))
                window.display()
            }
            func inspect(_ stage: StaticString) {
                ConsoleTrace.sample(stage, view.anchor.id, Int(view.anchor.offset))
            }
            store.isLogTailPaused = true
            await settle()
            view.contentView.scroll(to: NSPoint(x: 0, y: view.contentView.bounds.minY - 600))
            await settle()
            let held = view.anchor
            inspect("Manual")
            await supervisor.benchmarkChunk((cap..<(cap+100)).map(record).joined())
            await settle()
            inspect("Paused")
            precondition(view.anchor.id == held.id && abs(view.anchor.offset - held.offset) < 2)
            window.setContentSize(NSSize(width: 980, height: 680))
            await settle()
            inspect("Resize")
            precondition(view.anchor.id == held.id && abs(view.anchor.offset - held.offset) < 2)
            let json = store.displayedLogRows.first { $0.sequence > held.id && $0.message.contains("id") }!
            store.openOrToggleStructuredLogEntry(json.sequence, mode: .primary)
            await settle()
            inspect("Expansion")
            precondition(view.anchor.id == held.id && abs(view.anchor.offset - held.offset) < 2)
            await supervisor.benchmarkChunk(((cap+100)..<(cap*2+100)).map(record).joined())
            await settle()
            inspect("Expired")
            precondition(view.anchor.id == store.displayedLogRows[0].sequence)
            store.isLogTailPaused = false
            await settle()
            inspect("Resumed")
            precondition(abs(view.contentView.bounds.maxY - view.documentView!.frame.height) < 2)
            store.logSearchMode = .find
            store.logSearchQuery = "match"
            while store.isLogSearchPending { try? await Task.sleep(for: .milliseconds(2)) }
            store.activeSearchMatchIndex = cap
            store.stepDisplayedMatch(delta: 0)
            await settle()
            inspect("Find")
            let target = store.searchScrollTargetSequence!
            precondition(view.anchor.id <= target && target - view.anchor.id < 50)
            link.invalidate()
            return
        }
        if args.contains("search") {
            store.logSearchMode = .find
            for query in ["absent", "9999", "match"] {
                ConsoleTrace.event("Edit")
                store.logSearchQuery = query
                while store.isLogSearchPending { try? await Task.sleep(for: .milliseconds(1)) }
                let count = store.displayedLogIndex.totalCount
                ConsoleTrace.sample("Result", UInt64(count))
            }
            var checksum: UInt64 = 0
            ConsoleTrace.event("WarmBegin")
            for i in 0..<1000 {
                let location = store.stepSearchMatch(delta: i.isMultiple(of: 2) ? -1 : 1)!
                checksum &+= location.entrySequence &* 2 &+ UInt64(location.matchIndexInSegment)
            }
            ConsoleTrace.sample("WarmEnd", checksum)
            store.logSearchMode = .filter
            store.logSearchQuery = "9999"
            ConsoleTrace.sample("Filter", UInt64(store.filteredConsoleLogEntries.count))
            store.toggleMutedLogTarget(store.logSession.targets[0].targetID)
            store.toggleMutedLogTarget(store.logSession.targets[0].targetID)
            store.logSearchQuery = ""
            store.toggleExpandedStructuredLogEntry(11)
            try? await Task.sleep(for: .milliseconds(300))
            ConsoleTrace.sample("Expanded", UInt64(store.currentExpandedStructuredPayloads().count))
            link.invalidate()
            return
        }
        let burst = args.contains("burst")
        let stress = args.contains("stress")
        let producer = Task.detached {
            for tick in 0..<(seconds*100) {
                if !burst { try? await clock.sleep(until: start + .milliseconds(tick*10)) }
                let lo = cap + tick * rate / 100
                let hi = cap + (tick+1) * rate / 100
                var chunk = (lo..<hi).map(record).joined()
                if stress && tick % 1000 == 0 {
                    let length = tick % 2000 == 0 ? 65536 : 1048576
                    let partial = "\(lo) {\"nested\": " + String(repeating: "x", count: length)
                    for part in stride(from: 0, to: length, by: 65536) {
                        await supervisor.benchmarkChunk(String(partial.utf8.dropFirst(part).prefix(65536).map { Character(UnicodeScalar($0)) }), source: tick % sources)
                    }
                    chunk = "\n" + ((lo+1)..<hi).map(record).joined()
                }
                ConsoleTrace.sample("Emit", UInt64(hi), hi-lo)
                await supervisor.benchmarkChunk(chunk, source: tick % sources)
                ConsoleTrace.sample("ReadReturn", UInt64(hi))
            }
            ConsoleTrace.event("ProducerDone")
        }
        if stress {
            let drawer = NSWindow(contentRect: NSRect(x: 20, y: 20, width: 420, height: 400),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            drawer.contentView = NSHostingView(rootView: LogDrawerView(store: store, processID: "fixture-0", onClose: {}))
            for cycle in 0..<(seconds/10) {
                try? await clock.sleep(until: start + .seconds(cycle*10+2))
                drawer.orderFrontRegardless()
                window.setContentSize(NSSize(width: cycle.isMultiple(of: 2) ? 1000 : 1120, height: 720))
                if let row = store.logSession.entries.last(where: { $0.message.contains("id") }) {
                    store.toggleExpandedStructuredLogEntry(row.sequence)
                }
                let frozen = store.freezeDisplayedLogs()
                let copied = await Task.detached(priority: .userInitiated) {
                    frozen.format(.visible).utf8.count
                }.value
                ConsoleTrace.sample("CopyBytes", UInt64(copied))
                try? await Task.sleep(for: .seconds(1))
                drawer.orderOut(nil)
                window.orderOut(nil)
                show()
            }
        }
        if !burst { try? await clock.sleep(until: start + .milliseconds(250)) }
        ConsoleTrace.event("Input")
        frames.pendingInput = true
        store.consoleSearchQuery = "node"
        if burst || args.contains("delay") {
            ConsoleTrace.event("BlockBegin")
            injectDelay()
            ConsoleTrace.event("BlockEnd")
        }
        if !stress && !burst {
            for i in 1...10 {
                try? await clock.sleep(until: start + .milliseconds(seconds * (250 + i*20)))
                ConsoleTrace.event("Input")
                frames.pendingInput = true
                store.consoleSearchQuery = i.isMultiple(of: 2) ? "node" : "nod"
            }
        }
        try? await clock.sleep(until: start + .milliseconds(seconds * 500))
        ConsoleTrace.event("Pause")
        store.isLogTailPaused = true
        frames.scrolling = true
        try? await clock.sleep(until: start + .milliseconds(seconds * 800))
        ConsoleTrace.event("Resume")
        frames.scrolling = false
        store.isLogTailPaused = false
        await producer.value
        try? await Task.sleep(for: .milliseconds(500))
        link.invalidate()
        let entries = store.logSession.entries
        let correct = entries.enumerated().allSatisfy { i, row in
            Int(row.message.prefix { $0.isNumber }) == seconds * rate + i
        }
        ConsoleTrace.sample("MainCPU", clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpuStart)
        ConsoleTrace.sample("Rows", UInt64(configured), heights)
        ConsoleTrace.sample("Final", entries.last?.sequence ?? 0, correct ? entries.count : -1)
    }
}
#endif
