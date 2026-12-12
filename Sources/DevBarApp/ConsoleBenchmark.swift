#if CONSOLE_BENCHMARK
import AppKit
import SwiftUI
import DevBarCore

private struct FixturePreferences: PreferencesPersisting {
    func load() -> AppPreferences { AppPreferences() }
    func save(_ preferences: AppPreferences) throws {}
}

private struct FixtureProbe: PortProbing {
    let samples = (0..<1000).map { i in
        RawProcessSample(process: RawProcessInfo(pid: Int32(100000+i), ppid: 1, pgid: Int32(100000+i),
            uid: getuid(), name: "node", commandLine: "node service-\(i)"))
    }
    func scanListeners() -> [RawPortSample] {
        samples.prefix(32).enumerated().map { RawPortSample(port: UInt16(3000+$0.offset), process: $0.element.process) }
    }
    func scanAllProcesses() -> [RawProcessSample] {
        Thread.sleep(forTimeInterval: 0.120)
        return samples
    }
    func inspectProcess(pid: Int32) -> RawProcessInfo? { samples.first { $0.process.pid == pid }?.process }
}

// A single trial per process avoids warming the first-open path between runs.
@main @MainActor
enum ConsoleBenchmark {
    static var offset: CGFloat?
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { await run() }
        app.run()
    }

    static func run() async {
        let mode = CommandLine.arguments[1]
        let busy = CommandLine.arguments.contains("busy")
        let store = RuntimeStore(preferencesStore: FixturePreferences(), portProbe: FixtureProbe(),
                                 openPollInterval: 30, aiCLIDiscoverer: { [] })
        await store.prepareConsoleBenchmark()
        let supervisor = store.supervisor
        await supervisor.benchmarkChunk((0..<400).map { "record \($0) {\"id\":\($0)}\n" }.joined())
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1120, height: 720),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let show: @MainActor () -> Void = {
            window.contentView = NSHostingView(rootView: ProcessConsoleWindowView(store: store))
            window.orderFrontRegardless()
            window.display()
        }
        if mode != "first" && mode != "tabs" {
            store.setConsoleWindowOpen(true)
            while store.refreshCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }
            if mode == "reopen" || mode == "controls" {
                store.selectConsoleTarget(.hostProcess(pid: 100000))
                show()
                while store.logSession.entries.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
                try? await Task.sleep(for: .milliseconds(100))
                window.orderOut(nil)
                window.contentView = nil
            }
            store.setConsoleWindowOpen(false)
            try? await Task.sleep(for: .milliseconds(30))
        }
        store.onOpenConsoleWindow = show
        let count = store.refreshCount
        if busy {
            Task.detached {
                for i in 0..<1000 {
                    await supervisor.benchmarkChunk("live \(i)\n")
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
        }
        ConsoleTrace.event("Trial")
        let start = ProcessInfo.processInfo.systemUptime
        var previous = start
        var worst = 0.0
        if mode == "target" { store.openConsole(for: .hostProcess(pid: 100000)) }
        else { store.openConsoleWindow() }
        ConsoleTrace.event("FirstDisplay")
        precondition(mode != "first" || store.selectedConsoleItems.isEmpty)
        if mode == "tabs" { try? await Task.sleep(for: .milliseconds(40)) }
        ConsoleTrace.event("Input")
        store.consoleSearchQuery = "node"
        if mode == "tabs" { store.consoleTab = .docker }
        var input = false
        var published = false
        while true {
            try? await Task.sleep(for: .milliseconds(4))
            let now = ProcessInfo.processInfo.systemUptime
            precondition(now-start < 10)
            worst = max(worst, now-previous)
            previous = now
            if !input && fieldHasQuery(window.contentView) {
                window.display()
                ConsoleTrace.event("InputDisplay")
                input = true
            }
            if !published && store.refreshCount > count {
                await Task.yield()
                window.display()
                ConsoleTrace.event("FreshDisplay")
                published = true
            }
            if input && published && now-start > 0.35 { break }
        }
        if mode == "controls" {
            store.isLogTailPaused = true
            try? await Task.sleep(for: .milliseconds(200))
            let held = offset
            let before = store.logSession.entries.count
            try? await Task.sleep(for: .milliseconds(500))
            print("held", held as Any, offset as Any, before, store.logSession.entries.count)
            precondition(held != nil && held == offset && store.logSession.entries.count > before)
            store.isLogTailPaused = false
            try? await Task.sleep(for: .milliseconds(500))
            print("resume", offset as Any)
            precondition((offset ?? 0) > (held ?? 0))
            store.logSearchQuery = "record 123"
            try? await Task.sleep(for: .milliseconds(200))
            let rows = store.filteredConsoleLogEntries
            precondition(rows.count == 1 && store.structuredBadgeInfo(for: rows[0]) != nil)
            store.toggleExpandedStructuredLogEntry(rows[0].sequence)
            try? await Task.sleep(for: .milliseconds(200))
            precondition(store.currentExpandedStructuredPayloads().count == 1)
            print("controls passed")
        }
        print("worst", worst*1000)
        fflush(nil)
        exit(0)
    }

    static func fieldHasQuery(_ view: NSView?) -> Bool {
        guard let view else { return false }
        if let field = view as? NSTextField, field.isEditable, field.stringValue == "node", !field.isHiddenOrHasHiddenAncestor { return true }
        return view.subviews.contains { fieldHasQuery($0) }
    }
}
#endif
