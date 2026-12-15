#if CONSOLE_BENCHMARK
import AppKit
import SwiftUI
import DevBarCore

private struct FixturePreferences: PreferencesPersisting {
    func load() -> AppPreferences { AppPreferences() }
    func save(_ preferences: AppPreferences) throws {}
}

private struct FixtureProbe: PortProbing {
    var logPath: String? = nil
    var slowInspection = false
    func inspectOpenFiles(pid: Int32) -> [ProcessOpenFile] {
        if slowInspection {
            ConsoleTrace.event("InspectionBegin")
            Thread.sleep(forTimeInterval: 1)
            ConsoleTrace.event("InspectionEnd")
        }
        guard let logPath else { return [] }
        return [ProcessOpenFile(fd: 1, kind: .regularFile, path: logPath)]
    }
    let samples = (0..<1000).map { i in
        let name = i == 0 && CommandLine.arguments.contains("seed") ? "python" : "node"
        return RawProcessSample(process: RawProcessInfo(pid: Int32(100000+i), ppid: 1, pgid: Int32(100000+i),
            uid: getuid(), name: name, commandLine: "\(name) service-\(i)"))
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
    static var awaitingLogDraw = false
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
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".log")
        let store = RuntimeStore(preferencesStore: FixturePreferences(), notesStore: LogNotesStore.inMemoryStore(), portProbe: FixtureProbe(logPath: mode == "file" ? file.path : nil, slowInspection: mode == "seed"),
                                 openPollInterval: 30, aiCLIDiscoverer: { [] })
        await store.prepareConsoleBenchmark()
        let supervisor = store.supervisor
        if !["live", "drawer", "seed", "stopped"].contains(mode) { await supervisor.benchmarkChunk((0..<400).map { "record \($0) {\"id\":\($0)}\n" }.joined()) }
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1120, height: 720),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let show: @MainActor () -> Void = {
            ConsoleTrace.event("HostingBegin")
            window.contentView = NSHostingView(rootView: ProcessConsoleWindowView(store: store))
            ConsoleTrace.event("OrderBegin")
            window.orderFrontRegardless()
            ConsoleTrace.event("DisplayBegin")
            window.display()
            ConsoleTrace.event("DisplayEnd")
        }
        if mode == "seed" || mode == "stopped" {
            store.setConsoleWindowOpen(true)
            while store.refreshCount == 0 { try? await Task.sleep(for: .milliseconds(10)) }
            var items: Set<ConsoleSidebarItem> = [.hostProcess(pid: 100000)]
            if mode == "stopped" {
                let job = SavedProjectProcess(name: "fixture", command: "/usr/bin/seq 1 400",
                                               workingDirectory: "/tmp", port: nil)
                let project = store.createSavedProject(name: "fixture", processes: [job])
                await store.startSavedProcesses([(projectID: project.id, processID: job.id)])
                items.insert(.savedProcess(projectID: project.id, processID: job.id))
            } else {
                await supervisor.benchmarkChunk((0..<400).map(record).joined(), command: "python")
            }
            for _ in 0..<200 {
                if store.supervisedProcesses.first?.logBuffer.count == 400 { break }
                try? await Task.sleep(for: .milliseconds(10))
            }
            precondition(store.supervisedProcesses.first?.logBuffer.count == 400)
            show()
            try? await Task.sleep(for: .milliseconds(500))
            ConsoleTrace.event("SeedSelection")
            store.selectedConsoleItems = items
            for _ in 0..<200 {
                if store.logSession.entryCount == 400 { break }
                try? await Task.sleep(for: .milliseconds(10))
            }
            precondition(store.logSession.entryCount == 400)
            await Task.yield()
            window.display()
            ConsoleTrace.event("SeedDisplay")
            try? await Task.sleep(for: .milliseconds(1100))
            fflush(nil)
            exit(0)
        }
        if mode == "notes" {
            store.setConsoleWindowOpen(true)
            while store.refreshCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }
            store.selectConsoleTarget(.hostProcess(pid: 100000))
            show()
            while store.logSession.entryCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }
            await notesTrial(store, window, busy)
            fflush(nil)
            exit(0)
        }
        if mode == "drawer" {
            await drawer(store, window)
            fflush(nil)
            exit(0)
        }
        if mode == "file" {
            try! Data("seed\n".utf8).write(to: file)
            store.setConsoleWindowOpen(true)
            while store.refreshCount == 0 { try? await Task.sleep(for: .milliseconds(10)) }
            store.selectConsoleTarget(.hostProcess(pid: 100001))
            show()
            for _ in 0..<200 {
                if store.logSession.entryCount > 0 { break }
                try? await Task.sleep(for: .milliseconds(10))
            }
            precondition(store.logSession.entryCount == 1)
            let handle = try! FileHandle(forWritingTo: file)
            try! handle.seekToEnd()
            ConsoleTrace.event("IdleStart")
            try? await Task.sleep(for: .seconds(5))
            ConsoleTrace.event("IdleEnd")
            for i in 0..<20 {
                ConsoleTrace.sample("Write", UInt64(i))
                try! handle.write(contentsOf: Data(record(i).utf8))
                for _ in 0..<200 {
                    if store.logSession.entryCount == i + 2 { break }
                    try? await Task.sleep(for: .milliseconds(2))
                }
                precondition(store.logSession.entryCount == i + 2)
                await Task.yield()
                window.display()
                ConsoleTrace.sample("FileDisplay", UInt64(i))
            }
            try? handle.close()
            try? FileManager.default.removeItem(at: file)
            fflush(nil)
            exit(0)
        }
        if mode == "live" {
            await replay(store, window, show)
            fflush(nil)
            exit(0)
        }
        if mode != "first" && mode != "tabs" {
            store.setConsoleWindowOpen(true)
            while store.refreshCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }
            if mode == "reopen" || mode == "controls" {
                store.selectConsoleTarget(.hostProcess(pid: 100000))
                show()
                while store.logSession.entryCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }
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
        awaitingLogDraw = true
        ConsoleTrace.event("Trial")
        let start = ProcessInfo.processInfo.systemUptime
        var previous = start
        var worst = 0.0
        if mode == "target" { store.openConsole(for: .hostProcess(pid: 100000)) }
        else { store.openConsoleWindow() }
        ConsoleTrace.event("FirstDisplay")
        var postPrevious = ProcessInfo.processInfo.systemUptime
        var postWorst = 0.0
        if mode == "target" {
            precondition(store.selectedConsoleTarget == .hostProcess(pid: 100000))
            precondition(store.consoleTab == .dev && store.consoleDetailTab == .logs)
            let layout = store.runtimeLayout
            let group = (layout.projects + layout.other).first { $0.consoleSidebarItems.contains(.hostProcess(pid: 100000)) }
            precondition(group.map { store.isGroupExpanded($0.id, kind: $0.kind) } == true)
        }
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
            postWorst = max(postWorst, now - postPrevious)
            postPrevious = now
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
            if input && published && (mode != "target" || !awaitingLogDraw) && now-start > 0.35 { break }
        }
        if mode == "controls" {
            store.isLogTailPaused = true
            try? await Task.sleep(for: .milliseconds(200))
            let held = offset
            let before = store.logSession.entryCount
            try? await Task.sleep(for: .milliseconds(500))
            print("held", held as Any, offset as Any, before, store.logSession.entryCount)
            precondition(held != nil && held == offset && store.logSession.entryCount > before)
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
        print("postWorst", postWorst*1000)
        print("worst", worst*1000)
        fflush(nil)
        exit(0)
    }

    static func fieldHasQuery(_ view: NSView?, query: String = "node") -> Bool {
        guard let view else { return false }
        if let field = view as? NSTextField, field.isEditable, field.stringValue == query, !field.isHiddenOrHasHiddenAncestor { return true }
        return view.subviews.contains { fieldHasQuery($0, query: query) }
    }
}
#endif
