import Foundation
import Testing
@testable import DevBarCore

private final class MutableHistoryPortProbe: PortProbing, @unchecked Sendable {
    var listenerSamples: [RawPortSample]

    init(listenerSamples: [RawPortSample] = []) {
        self.listenerSamples = listenerSamples
    }

    func scanListeners() -> [RawPortSample] {
        listenerSamples
    }

    func inspectProcess(pid: Int32) -> RawProcessInfo? {
        listenerSamples.first { $0.process.pid == pid }?.process
    }
}

private final class HistoryClock: @unchecked Sendable {
    var now: Date

    init(_ initial: Date) {
        self.now = initial
    }
}

@MainActor
@Test func runtimeStoreRecordsNonSystemNoisePortsDeduplicatesAndTagsDocker() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-history-\(UUID().uuidString)", isDirectory: true)
    let demoDir = tempBase.appendingPathComponent("demo", isDirectory: true)
    try FileManager.default.createDirectory(at: demoDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let prefsURL = tempBase.appendingPathComponent("prefs.json")
    let prefsStore = PreferencesStore(jsonFileURL: prefsURL)
    let clock = HistoryClock(Date(timeIntervalSince1970: 1_700_000_000))

    let viteProc = RawProcessInfo(
        pid: 101,
        ppid: 1,
        pgid: 101,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: demoDir.path + "/",
        commandLine: "pnpm   dev"
    )
    let controlCenter = RawProcessInfo(
        pid: 202,
        ppid: 1,
        pgid: 202,
        uid: 501,
        name: "ControlCenter",
        executablePath: "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter",
        workingDirectory: "/"
    )

    let probe = MutableHistoryPortProbe(listenerSamples: [
        RawPortSample(port: 5173, process: viteProc, cpuPercent: 1.5),
        RawPortSample(port: 5000, process: controlCenter, cpuPercent: 0.2)
    ])

    let store = RuntimeStore(
        featureFlags: DevBarFeatureFlags(isProcessHistoryEnabled: true),
        preferencesStore: prefsStore,
        portProbe: probe,
        dateProvider: { clock.now }
    )

    await store.refreshNow()

    // System noise (:5000 ControlCenter) is excluded; :5173 is recorded
    #expect(store.preferences.portHistory.count == 1)
    let recorded = try #require(store.preferences.portHistory.first)
    #expect(recorded.port == 5173)
    #expect(recorded.processName == "node")
    #expect(recorded.command == "pnpm dev")
    #expect(recorded.workingDirectory == CanonicalPath.resolve(demoDir.path))
    #expect(recorded.isDocker == false)
    #expect(recorded.firstSeenAt == clock.now)
    #expect(recorded.lastSeenAt == clock.now)
    #expect(prefsStore.load().portHistory.count == 1)

    // Add a compose port and advance clock by 120s; verify deduplication + Docker tagging
    clock.now = Date(timeIntervalSince1970: 1_700_000_120)
    probe.listenerSamples = [
        RawPortSample(
            port: 5173,
            process: RawProcessInfo(
                pid: 303,
                ppid: 1,
                pgid: 303,
                uid: 501,
                name: "node",
                executablePath: "/opt/homebrew/bin/node",
                workingDirectory: demoDir.path,
                commandLine: "pnpm dev"
            ),
            cpuPercent: 2.0
        )
    ]
    let composePort = ListeningPort(
        id: "compose:5432:c1:db",
        port: 5432,
        pid: 0,
        processName: "db (compose)",
        workingDirectory: demoDir.path,
        rootWorkingDirectory: demoDir.path,
        tier: .workspaceOwned,
        source: .composeService,
        composeProjectName: "demo",
        composeServiceName: "db",
        isRestartable: false
    )
    await store.applyComposeSnapshot(stacks: [], ports: [composePort], daemonOnline: true)

    #expect(store.preferences.portHistory.count == 2)
    let updatedVite = try #require(store.preferences.portHistory.first { $0.port == 5173 })
    #expect(updatedVite.firstSeenAt == Date(timeIntervalSince1970: 1_700_000_000))
    #expect(updatedVite.lastSeenAt == Date(timeIntervalSince1970: 1_700_000_120))
    #expect(updatedVite.isDocker == false)

    let dockerItem = try #require(store.preferences.portHistory.first { $0.port == 5432 })
    #expect(dockerItem.isDocker == true)
    #expect(dockerItem.processName == "db (compose)")
    #expect(prefsStore.load().portHistory.count == 2)

    // Clear stopped history keeps live ports (:5173 and :5432), removes stopped ones
    probe.listenerSamples = []
    await store.applyComposeSnapshot(stacks: [], ports: [], daemonOnline: true)
    // Bring :5173 back live while :5432 stays stopped
    probe.listenerSamples = [
        RawPortSample(port: 5173, process: viteProc, cpuPercent: 1.0)
    ]
    await store.refreshNow()
    store.clearStoppedHistory()
    #expect(store.preferences.portHistory.map(\.port) == [5173])

    store.removeHistoryItem(id: updatedVite.id)
    #expect(store.preferences.portHistory.isEmpty)
}

@MainActor
@Test func runtimeStorePrunesPortHistoryTo200MostRecentEntries() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-history-cap-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempBase, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    // Pre-seed 200 items with timestamps t+1 ... t+200
    let seedItems: [PortHistoryItem] = (1...200).map { offset in
        let ts = baseDate.addingTimeInterval(TimeInterval(offset))
        return PortHistoryItem(
            port: UInt16(10000 + offset),
            processName: "node",
            command: "node srv-\(offset).js",
            workingDirectory: tempBase.path,
            isDocker: false,
            firstSeenAt: ts,
            lastSeenAt: ts
        )
    }
    try prefsStore.save(AppPreferences(portHistory: seedItems))

    let newDate = baseDate.addingTimeInterval(500)
    let probe = MutableHistoryPortProbe(listenerSamples: [
        RawPortSample(
            port: 19999,
            process: RawProcessInfo(
                pid: 777,
                ppid: 1,
                pgid: 777,
                uid: 501,
                name: "node",
                executablePath: "/opt/homebrew/bin/node",
                workingDirectory: tempBase.path,
                commandLine: "node newest.js"
            ),
            cpuPercent: 0.5
        )
    ])

    let store = RuntimeStore(
        featureFlags: DevBarFeatureFlags(isProcessHistoryEnabled: true),
        preferencesStore: prefsStore,
        portProbe: probe,
        dateProvider: { newDate }
    )
    await store.refreshNow()

    #expect(store.preferences.portHistory.count == 200)
    #expect(store.preferences.portHistory.first?.port == 19999)
    // Oldest entry (port 10001, t+1) should have been evicted
    #expect(!store.preferences.portHistory.contains(where: { $0.port == 10001 }))
    #expect(store.preferences.portHistory.contains(where: { $0.port == 10002 }))
}

@MainActor
@Test func runtimeStoreExcludesEphemeralTestAndIgnoredPortsFromHistory() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-history-ephemeral-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempBase, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let ignoredRule = IgnoredProcessRule.hostProcess(
        processName: "python3",
        commandLine: "python3 ignored_worker.py",
        workingDirectory: tempBase.path
    )
    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    try prefsStore.save(AppPreferences(ignoredProcessRules: [ignoredRule]))

    let ephemeralPython = RawProcessInfo(
        pid: 401,
        ppid: 1,
        pgid: 401,
        uid: 501,
        name: "Python",
        executablePath: "/Library/Developer/CommandLineTools/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python",
        workingDirectory: tempBase.path,
        commandLine: "/usr/bin/python3 -u -c \"import socket; s=socket.socket()\""
    )
    let ignoredPython = RawProcessInfo(
        pid: 402,
        ppid: 1,
        pgid: 402,
        uid: 501,
        name: "python3",
        executablePath: "/usr/bin/python3",
        workingDirectory: tempBase.path,
        commandLine: "python3 ignored_worker.py"
    )
    let normalServer = RawProcessInfo(
        pid: 403,
        ppid: 1,
        pgid: 403,
        uid: 501,
        name: "python3",
        executablePath: "/usr/bin/python3",
        workingDirectory: tempBase.path,
        commandLine: "python3 -m http.server 8000"
    )

    let probe = MutableHistoryPortProbe(listenerSamples: [
        RawPortSample(port: 63193, process: ephemeralPython, cpuPercent: 0.1),
        RawPortSample(port: 8001, process: ignoredPython, cpuPercent: 0.1),
        RawPortSample(port: 8000, process: normalServer, cpuPercent: 0.2)
    ])

    let store = RuntimeStore(
        featureFlags: DevBarFeatureFlags(isProcessHistoryEnabled: true),
        preferencesStore: prefsStore,
        portProbe: probe,
        dateProvider: { Date(timeIntervalSince1970: 1_700_000_000) }
    )
    await store.refreshNow()

    #expect(store.preferences.portHistory.map(\.port) == [8000])
}

@MainActor
@Test func runtimeStoreSkipsHistoryRecordingWhenFeatureFlagIsDisabled() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-history-disabled-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempBase, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    #expect(DevBarFeatureFlags.default.isProcessHistoryEnabled == true)

    let existingDate = Date(timeIntervalSince1970: 1_699_000_000)
    let existingItem = PortHistoryItem(
        port: 4000,
        processName: "node",
        command: "node old.js",
        workingDirectory: tempBase.path,
        isDocker: false,
        firstSeenAt: existingDate,
        lastSeenAt: existingDate
    )
    let prefsURL = tempBase.appendingPathComponent("prefs.json")
    let prefsStore = PreferencesStore(jsonFileURL: prefsURL)
    try prefsStore.save(AppPreferences(portHistory: [existingItem]))

    let probe = MutableHistoryPortProbe(listenerSamples: [
        RawPortSample(
            port: 3000,
            process: RawProcessInfo(
                pid: 501,
                ppid: 1,
                pgid: 501,
                uid: 501,
                name: "node",
                executablePath: "/opt/homebrew/bin/node",
                workingDirectory: tempBase.path,
                commandLine: "npm run dev"
            ),
            cpuPercent: 1.0
        )
    ])

    let store = RuntimeStore(
        featureFlags: DevBarFeatureFlags(isProcessHistoryEnabled: false),
        preferencesStore: prefsStore,
        portProbe: probe,
        dateProvider: { Date(timeIntervalSince1970: 1_700_000_000) }
    )

    #expect(store.featureFlags.isProcessHistoryEnabled == false)
    await store.refreshNow()

    // New port :3000 is NOT recorded and existing :4000 history entry is preserved untouched.
    #expect(store.preferences.portHistory == [existingItem])
    #expect(prefsStore.load().portHistory == [existingItem])
}
