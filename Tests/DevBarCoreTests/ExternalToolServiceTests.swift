import Foundation
import Testing
@testable import DevBarCore

@Test func externalToolServiceDiscoversInstalledBundlesAndBuildsLaunchArguments() {
    let fakeInstalledPaths: Set<String> = [
        "/Applications/Cursor.app",
        "/Applications/Visual Studio Code.app",
        "/Applications/Ghostty.app",
        "/System/Applications/Utilities/Terminal.app"
    ]

    let discovered = ExternalToolService.discoverTools(
        in: ["/Applications", "/System/Applications/Utilities"],
        directoryExists: { fakeInstalledPaths.contains($0) }
    )

    let ides = discovered.filter { $0.kind == .ide }
    let terminals = discovered.filter { $0.kind == .terminal }

    #expect(ides.map(\.name) == ["Cursor", "Visual Studio Code"])
    #expect(terminals.map(\.name) == ["Ghostty", "Terminal"])

    // Preferred selection falls back cleanly when unset or honors explicit bundle ID
    let vsCode = ExternalToolService.selectPreferredTool(
        kind: .ide,
        preferredBundleID: "com.microsoft.VSCode",
        installed: discovered
    )
    #expect(vsCode?.name == "Visual Studio Code")

    // IDE directory open command
    let ideSpec = ExternalToolService.buildLaunchSpec(
        directoryPath: "/Users/dev/code/my-saas",
        tool: ides[0]
    )
    #expect(ideSpec == LaunchCommandSpec(
        executable: "/usr/bin/open",
        arguments: ["-a", "/Applications/Cursor.app", "/Users/dev/code/my-saas"]
    ))

    // Terminal interactive command launch for Ghostty and macOS Terminal
    let ghosttyCmdSpec = ExternalToolService.buildLaunchSpec(
        directoryPath: "/Users/dev/code/my-saas",
        tool: terminals[0],
        command: "pnpm run dev"
    )
    #expect(ghosttyCmdSpec.executable == "/usr/bin/open")
    #expect(ghosttyCmdSpec.arguments.contains("--working-directory=/Users/dev/code/my-saas"))

    let appleTerminalSpec = ExternalToolService.buildLaunchSpec(
        directoryPath: "/Users/dev/code/my-saas",
        tool: terminals[1],
        command: "pnpm run dev"
    )
    #expect(appleTerminalSpec.executable == "/usr/bin/osascript")
    #expect(appleTerminalSpec.arguments.last?.contains("pnpm run dev") == true)

    // Finder open spec normalizes paths cleanly
    let finderSpec = ExternalToolService.buildFinderOpenSpec(directoryPath: "/Users/dev/code/my-saas/")
    #expect(finderSpec == LaunchCommandSpec(
        executable: "/usr/bin/open",
        arguments: ["/Users/dev/code/my-saas"]
    ))
}

private final class SpyToolLauncher: ExternalToolLaunching, @unchecked Sendable {
    private let lock = NSLock()
    var revealedPaths: [String] = []
    var openedWorkspaces: [(path: String, bundleID: String)] = []

    func discoverInstalledTools() -> [ExternalToolApp] {
        [
            ExternalToolApp(name: "Cursor", bundleIdentifier: "com.todesktop.230313mzl4w4u92", appBundlePath: "/Applications/Cursor.app", kind: .ide)
        ]
    }

    func openWorkspace(directoryPath: String, with tool: ExternalToolApp, command: String?) throws {
        lock.withLock {
            openedWorkspaces.append((directoryPath, tool.bundleIdentifier))
        }
    }

    func revealInFinder(directoryPath: String) throws {
        lock.withLock {
            revealedPaths.append(directoryPath)
        }
    }
}

private struct InMemoryPreferencesStore: PreferencesPersisting {
    func load() -> AppPreferences { AppPreferences() }
    func save(_ preferences: AppPreferences) throws {}
}

@MainActor
@Test func runtimeStoreOpenInFinderAndOpenInIDEDelegateToExternalToolLauncher() {
    let spy = SpyToolLauncher()
    let store = RuntimeStore(
        preferencesStore: InMemoryPreferencesStore(),
        toolLauncher: spy
    )

    store.openInFinder(folderPath: "/Users/dev/docker/local-infra")
    store.openInIDE(workspacePath: "/Users/dev/docker/local-infra")

    #expect(spy.revealedPaths == ["/Users/dev/docker/local-infra"])
    #expect(spy.openedWorkspaces.count == 1)
    #expect(spy.openedWorkspaces.first?.path == "/Users/dev/docker/local-infra")
    #expect(spy.openedWorkspaces.first?.bundleID == "com.todesktop.230313mzl4w4u92")
}
