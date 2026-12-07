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
}
