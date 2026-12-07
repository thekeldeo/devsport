import Foundation
import Testing
@testable import DevBarCore

private final class SpyLoginItemManager: LoginItemManaging, @unchecked Sendable {
    private let lock = NSLock()
    var enabledState = false
    var calls: [Bool] = []

    func isEnabled() -> Bool {
        lock.withLock { enabledState }
    }

    func setEnabled(_ enabled: Bool) throws {
        lock.withLock {
            enabledState = enabled
            calls.append(enabled)
        }
    }
}

private struct FakeToolLauncher: ExternalToolLaunching {
    let tools: [ExternalToolApp]
    func discoverInstalledTools() -> [ExternalToolApp] { tools }
    func openWorkspace(directoryPath: String, with tool: ExternalToolApp, command: String?) throws {}
    func revealInFinder(directoryPath: String) throws {}
}

@MainActor
@Test func preferenceEditsImmediatelyUpdateRuntimeStoreWorkspaceIndexToolsAndLoginItem() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-settings-\(UUID().uuidString)", isDirectory: true)
    let workspaceRoot = tempBase.appendingPathComponent("code", isDirectory: true)
    let sampleRepo = workspaceRoot.appendingPathComponent("billing-api", isDirectory: true)
    try FileManager.default.createDirectory(at: sampleRepo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    // Initialize a real Git repo in sampleRepo
    let gitProc = Process()
    gitProc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    gitProc.arguments = ["init", "-b", "main"]
    gitProc.currentDirectoryURL = sampleRepo
    var env = ProcessInfo.processInfo.environment
    env["GIT_AUTHOR_NAME"] = "Test"
    env["GIT_AUTHOR_EMAIL"] = "test@example.com"
    env["GIT_COMMITTER_NAME"] = "Test"
    env["GIT_COMMITTER_EMAIL"] = "test@example.com"
    gitProc.environment = env
    try gitProc.run()
    gitProc.waitUntilExit()
    try "readme".write(to: sampleRepo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
    let addProc = Process()
    addProc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    addProc.arguments = ["add", "."]
    addProc.currentDirectoryURL = sampleRepo
    addProc.environment = env
    try addProc.run()
    addProc.waitUntilExit()
    let commitProc = Process()
    commitProc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    commitProc.arguments = ["commit", "-m", "init"]
    commitProc.currentDirectoryURL = sampleRepo
    commitProc.environment = env
    try commitProc.run()
    commitProc.waitUntilExit()

    let prefsFile = tempBase.appendingPathComponent("prefs.json")
    let prefsStore = PreferencesStore(jsonFileURL: prefsFile)
    let loginSpy = SpyLoginItemManager()
    let fakeTools = [
        ExternalToolApp(name: "Cursor", bundleIdentifier: "com.cursor", appBundlePath: "/Applications/Cursor.app", kind: .ide),
        ExternalToolApp(name: "Zed", bundleIdentifier: "dev.zed.Zed", appBundlePath: "/Applications/Zed.app", kind: .ide),
        ExternalToolApp(name: "Ghostty", bundleIdentifier: "com.mitchellh.ghostty", appBundlePath: "/Applications/Ghostty.app", kind: .terminal),
        ExternalToolApp(name: "Terminal", bundleIdentifier: "com.apple.Terminal", appBundlePath: "/System/Applications/Utilities/Terminal.app", kind: .terminal)
    ]

    let store = RuntimeStore(
        preferencesStore: prefsStore,
        toolLauncher: FakeToolLauncher(tools: fakeTools),
        loginItemManager: loginSpy
    )

    // 1. Adding a watched workspace root persists and triggers immediate repo discovery
    store.updatePreferences { $0.addWorkspaceRoot(workspaceRoot.path) }
    for _ in 0..<30 {
        if store.repositories.contains(where: { $0.name == "billing-api" }) { break }
        try await Task.sleep(nanoseconds: 30_000_000)
    }
    #expect(store.repositories.map(\.name) == ["billing-api"])

    // 2. Selecting preferred IDE & Terminal updates RuntimeStore immediately
    store.updatePreferences {
        $0.preferredIDEBundleID = "dev.zed.Zed"
        $0.preferredTerminalBundleID = "com.apple.Terminal"
        $0.setRestartCommand("go run ./cmd/server", forWorkspace: sampleRepo.path)
    }
    #expect(store.selectedIDE?.name == "Zed")
    #expect(store.selectedTerminal?.name == "Terminal")
    #expect(store.preferences.restartCommand(forWorkspace: sampleRepo.path) == "go run ./cmd/server")

    // 3. Toggling Launch at Login calls LoginItemManaging and persists
    store.setLaunchAtLogin(true)
    #expect(store.preferences.launchAtLogin)
    #expect(loginSpy.calls == [true])

    store.setLaunchAtLogin(false)
    #expect(!store.preferences.launchAtLogin)
    #expect(loginSpy.calls == [true, false])

    // 4. Reloading PreferencesStore from disk preserves all edits
    let reloaded = prefsStore.load()
    #expect(reloaded.preferredIDEBundleID == "dev.zed.Zed")
    #expect(reloaded.preferredTerminalBundleID == "com.apple.Terminal")
    #expect(!reloaded.launchAtLogin)
}
