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

@Test func externalToolServiceBuildsFileAtLineOpenSpecsAcrossIDEs() {
    let cursor = ExternalToolApp(name: "Cursor", bundleIdentifier: "com.todesktop.230313mzl4w4u92", appBundlePath: "/Applications/Cursor.app", kind: .ide)
    let vscode = ExternalToolApp(name: "Visual Studio Code", bundleIdentifier: "com.microsoft.VSCode", appBundlePath: "/Applications/Visual Studio Code.app", kind: .ide)
    let zed = ExternalToolApp(name: "Zed", bundleIdentifier: "dev.zed.Zed", appBundlePath: "/Applications/Zed.app", kind: .ide)
    let sublime = ExternalToolApp(name: "Sublime Text", bundleIdentifier: "com.sublimetext.4", appBundlePath: "/Applications/Sublime Text.app", kind: .ide)
    let xcode = ExternalToolApp(name: "Xcode", bundleIdentifier: "com.apple.dt.Xcode", appBundlePath: "/Applications/Xcode.app", kind: .ide)
    let idea = ExternalToolApp(name: "IntelliJ IDEA", bundleIdentifier: "com.jetbrains.intellij", appBundlePath: "/Applications/IntelliJ IDEA.app", kind: .ide)

    let execs: Set<String> = [
        "/Applications/Cursor.app/Contents/Resources/app/bin/cursor",
        "/Applications/Zed.app/Contents/MacOS/cli",
        "/Applications/Sublime Text.app/Contents/SharedSupport/bin/subl",
        "/usr/bin/xed"
    ]

    let cursorSpec = ExternalToolService.buildFileOpenSpec(
        filePath: "/repo/src/app.ts",
        line: 42,
        column: 7,
        tool: cursor,
        isExecutable: { execs.contains($0) }
    )
    #expect(cursorSpec == LaunchCommandSpec(
        executable: "/Applications/Cursor.app/Contents/Resources/app/bin/cursor",
        arguments: ["--goto", "/repo/src/app.ts:42:7"]
    ))

    // Missing CLI falls back to `open -a`
    let vscodeFallback = ExternalToolService.buildFileOpenSpec(
        filePath: "/repo/src/app.ts",
        line: 42,
        column: nil,
        tool: vscode,
        isExecutable: { execs.contains($0) }
    )
    #expect(vscodeFallback == LaunchCommandSpec(
        executable: "/usr/bin/open",
        arguments: ["-a", "/Applications/Visual Studio Code.app", "/repo/src/app.ts"]
    ))

    let zedSpec = ExternalToolService.buildFileOpenSpec(
        filePath: "/repo/main.rs",
        line: 10,
        column: 2,
        tool: zed,
        isExecutable: { execs.contains($0) }
    )
    #expect(zedSpec == LaunchCommandSpec(
        executable: "/Applications/Zed.app/Contents/MacOS/cli",
        arguments: ["/repo/main.rs:10:2"]
    ))

    let sublimeSpec = ExternalToolService.buildFileOpenSpec(
        filePath: "/repo/main.py",
        line: 88,
        column: nil,
        tool: sublime,
        isExecutable: { execs.contains($0) }
    )
    #expect(sublimeSpec == LaunchCommandSpec(
        executable: "/Applications/Sublime Text.app/Contents/SharedSupport/bin/subl",
        arguments: ["/repo/main.py:88"]
    ))

    let xcodeSpec = ExternalToolService.buildFileOpenSpec(
        filePath: "/repo/App.swift",
        line: 12,
        column: 5,
        tool: xcode,
        isExecutable: { execs.contains($0) }
    )
    #expect(xcodeSpec == LaunchCommandSpec(
        executable: "/usr/bin/xed",
        arguments: ["--line", "12", "/repo/App.swift"]
    ))

    let ideaSpec = ExternalToolService.buildFileOpenSpec(
        filePath: "/repo/Main.java",
        line: 19,
        column: nil,
        tool: idea,
        isExecutable: { execs.contains($0) }
    )
    #expect(ideaSpec == LaunchCommandSpec(
        executable: "/usr/bin/open",
        arguments: ["-a", "/Applications/IntelliJ IDEA.app", "--args", "--line", "19", "/repo/Main.java"]
    ))

    let defaultSpec = ExternalToolService.buildFileOpenSpec(
        filePath: "/repo/README.md",
        line: 1,
        column: nil,
        tool: nil
    )
    #expect(defaultSpec == LaunchCommandSpec(
        executable: "/usr/bin/open",
        arguments: ["/repo/README.md"]
    ))
}
