import Foundation
import Testing
@testable import DevBarCore

private final class SpyAIToolLauncher: ExternalToolLaunching, @unchecked Sendable {
    private let lock = NSLock()
    var installedTools: [ExternalToolApp] = []
    var openedWorkspaces: [(directoryPath: String, bundleID: String, command: String?)] = []

    func discoverInstalledTools() -> [ExternalToolApp] {
        lock.withLock { installedTools }
    }

    func openWorkspace(directoryPath: String, with tool: ExternalToolApp, command: String?) throws {
        lock.withLock {
            openedWorkspaces.append((directoryPath, tool.bundleIdentifier, command))
        }
    }

    func revealInFinder(directoryPath: String) throws {}
}

@Test func aiLogExportServiceFormatsMarkdownBundleWithSelectionOr500Cap() {
    let services = [
        AILogServiceMetadata(
            name: "api",
            targetIdentifier: "PID 1234",
            command: "pnpm dev",
            workingDirectory: "/Users/dev/app/api",
            ports: [3000]
        ),
        AILogServiceMetadata(
            name: "postgres",
            targetIdentifier: "Container c-pg",
            command: nil,
            workingDirectory: "/Users/dev/app",
            ports: [5432]
        )
    ]

    let entries = (1...600).map { idx in
        LogEntry(
            sequence: UInt64(idx),
            timestamp: Date(timeIntervalSince1970: 1_700_000_000 + Double(idx)),
            source: .supervised,
            severity: idx == 599 ? .error : .info,
            message: "line-\(idx)",
            targetID: "pid:1234",
            serviceLabel: "api",
            serviceColorIndex: 0
        )
    }

    // 1. Unselected -> capped to last 500 with truncation notice
    let cappedContext = AILogExportContext(
        services: services,
        filters: AILogFilterSummary(
            searchQuery: "err",
            searchMode: .find,
            sourceFilter: .all,
            minimumSeverity: .info,
            mutedServiceLabels: ["postgres"]
        ),
        visibleEntries: entries,
        selectedEntryIDs: []
    )

    let cappedMarkdown = AILogExportService.formatMarkdownBundle(cappedContext)
    #expect(cappedMarkdown.contains("### api"))
    #expect(cappedMarkdown.contains("PID 1234"))
    #expect(cappedMarkdown.contains("`pnpm dev`"))
    #expect(cappedMarkdown.contains("`/Users/dev/app/api`"))
    #expect(cappedMarkdown.contains(":3000"))
    #expect(cappedMarkdown.contains("Muted Services: postgres"))
    #expect(cappedMarkdown.contains("500 of 600"))
    #expect(cappedMarkdown.contains("line-101"))
    #expect(!cappedMarkdown.contains("line-100\n"))
    #expect(cappedMarkdown.contains("line-600"))

    // 2. Selected rows -> only selected rows exported without truncation notice
    let selectedContext = AILogExportContext(
        services: [services[0]],
        visibleEntries: entries,
        selectedEntryIDs: [5, 599]
    )
    let selectedMarkdown = AILogExportService.formatMarkdownBundle(selectedContext)
    #expect(selectedMarkdown.contains("Selected Rows (2)"))
    #expect(selectedMarkdown.contains("line-5"))
    #expect(selectedMarkdown.contains("line-599"))
    #expect(!selectedMarkdown.contains("line-600"))
    #expect(!selectedMarkdown.contains("truncated"))
}

@Test func aiLogExportServiceWrites0600TempFileAndDiscoversCLIs() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-ai-export-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let fileURL = try AILogExportService.writeTempMarkdownFile("# Log Bundle", in: tempDir)
    let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
    let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
    #expect(perms == 0o600)

    let executablePaths: Set<String> = [
        "/opt/homebrew/bin/claude",
        "/Users/tester/.local/bin/codex",
        "/usr/local/bin/opencode"
    ]
    let discovered = AILogExportService.discoverInstalledCLIs(
        pathEnvironment: "/usr/bin:/bin",
        homeDirectory: "/Users/tester",
        isExecutable: { executablePaths.contains($0) }
    )
    #expect(discovered.map(\.cli) == [.claude, .codex, .opencode])
    #expect(discovered.first?.executablePath == "/opt/homebrew/bin/claude")
}

@Test func aiLogExportServiceLaunchesSupportedTerminalAndFallsBackForUnsupportedTerminal() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-ai-launch-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let launcher = SpyAIToolLauncher()
    launcher.installedTools = [
        ExternalToolApp(
            name: "Ghostty",
            bundleIdentifier: "com.mitchellh.ghostty",
            appBundlePath: "/Applications/Ghostty.app",
            kind: .terminal
        ),
        ExternalToolApp(
            name: "Warp",
            bundleIdentifier: "dev.warp.Warp-Stable",
            appBundlePath: "/Applications/Warp.app",
            kind: .terminal
        )
    ]

    let agent = InstalledAIAgentCLI(cli: .claude, executablePath: "/opt/homebrew/bin/claude")
    let context = AILogExportContext(
        services: [
            AILogServiceMetadata(
                name: "web",
                targetIdentifier: "PID 777",
                workingDirectory: "/Users/dev/web"
            )
        ],
        visibleEntries: [
            LogEntry(sequence: 1, source: .supervised, severity: .error, message: "boom")
        ]
    )

    var clipboardText: String?
    let launchResult = AILogExportService.launch(
        agent: agent,
        context: context,
        preferredTerminalBundleID: "com.mitchellh.ghostty",
        toolLauncher: launcher,
        tempDirectory: tempDir,
        clipboardWriter: { clipboardText = $0 }
    )

    guard case let .launched(cli, terminalName, filePath) = launchResult else {
        Issue.record("Expected launch to succeed, got \(launchResult)")
        return
    }
    #expect(cli == .claude)
    #expect(terminalName == "Ghostty")
    #expect(FileManager.default.fileExists(atPath: filePath))
    #expect(launcher.openedWorkspaces.count == 1)
    #expect(launcher.openedWorkspaces.first?.directoryPath == "/Users/dev/web")
    #expect(launcher.openedWorkspaces.first?.command?.contains("/opt/homebrew/bin/claude") == true)
    #expect(launcher.openedWorkspaces.first?.command?.contains(filePath) == true)
    #expect(clipboardText == nil)

    // Unsupported terminal -> copies Markdown bundle to clipboard and returns fallback notice
    let fallbackResult = AILogExportService.launch(
        agent: agent,
        context: context,
        preferredTerminalBundleID: "dev.warp.Warp-Stable",
        toolLauncher: launcher,
        tempDirectory: tempDir,
        clipboardWriter: { clipboardText = $0 }
    )
    guard case let .copiedFallback(reason, _) = fallbackResult else {
        Issue.record("Expected fallback for Warp, got \(fallbackResult)")
        return
    }
    #expect(reason.contains("Warp"))
    #expect(clipboardText?.contains("# Devsport Log Context") == true)
}

@Test func frozenCopyAndAIContextRetainOriginalSelectionDuringRollover() async {
    var rows = (1...600).map {
        LogEntry(sequence: UInt64($0), source: .supervised, severity: $0 == 3 ? .error : .info,
                 message: "record-\($0)", serviceLabel: "fixture")
    }
    let snapshot = LogCopy(rows: rows, selected: [3, 1], includeService: true)
    let context = AILogExportContext(services: [.init(name: "fixture", targetIdentifier: "PID 42")],
                                     visibleEntries: rows, selectedEntryIDs: [3, 1])
    rows.removeAll()
    let output = await Task.detached {
        (snapshot.format(.selected), snapshot.format(.errors), snapshot.format(.last(100)),
         snapshot.format(.raw), AILogExportService.formatMarkdownBundle(context))
    }.value
    #expect(output.0.split(separator: "\n").map { $0.split(separator: " ").last! } == ["record-1", "record-3"])
    #expect(output.1.contains("record-3") && !output.1.contains("record-4"))
    #expect(output.2.split(separator: "\n").count == 100)
    #expect(output.3.hasPrefix("record-1\nrecord-2"))
    #expect(output.4.contains("fixture") && output.4.contains("record-3") && !output.4.contains("record-2"))
}

@Test func aiLogExportServiceFormatsNotesMarkdownAndLaunchesNotesWithWorkingDirFallback() throws {
    let ts = Date(timeIntervalSince1970: 1_700_000_000)
    let jsonNote = LogNoteEntry(
        entryTimestamp: ts,
        source: .docker,
        severity: .error,
        message: #"{"sql":"SELECT * FROM users WHERE id = $1","params":[42]}"#,
        serviceLabel: "api",
        annotation: "Investigate slow user lookup",
        tags: ["Bug", "SQL"],
        contextLines: [
            LogNoteContextLine(formattedTimestamp: "12:00:00.000", serviceLabel: "api", source: .docker, severity: .info, message: "before line"),
            LogNoteContextLine(formattedTimestamp: "12:00:00.100", serviceLabel: "api", source: .docker, severity: .error, message: "primary line", isPrimary: true)
        ],
        workingDirectory: "/Users/dev/api-repo"
    )
    let sqlNote = LogNoteEntry(
        entryTimestamp: ts.addingTimeInterval(1),
        source: .supervised,
        severity: .default,
        message: "SELECT * FROM jobs WHERE id = ? bindings=[7]",
        origin: .scratchpad,
        title: "Job Query"
    )

    let context = AINotesExportContext(
        notes: [jsonNote, sqlNote],
        services: [
            AILogServiceMetadata(
                name: "api",
                targetIdentifier: "PID 9001",
                command: "npm run start",
                workingDirectory: "/Users/dev/api-repo",
                ports: [8000],
                branch: "main"
            )
        ],
        filters: AINotesFilterSummary(searchQuery: "SELECT", tagFilter: "Bug")
    )
    let markdown = AILogExportService.formatNotesMarkdownBundle(context)

    #expect(markdown.contains("# Devsport Log Context"))
    #expect(markdown.contains("## Selected Services"))
    #expect(markdown.contains("### api"))
    #expect(markdown.contains("- Target: PID 9001"))
    #expect(markdown.contains("- Branch: `main`"))
    #expect(markdown.contains("- Command: `npm run start`"))
    #expect(markdown.contains("- Working Directory: `/Users/dev/api-repo`"))
    #expect(markdown.contains("- Listening Ports: :8000"))
    #expect(markdown.contains("Active Filters: Search: \"SELECT\" | Tag: Bug"))
    #expect(markdown.contains("## Note 1: api"))
    #expect(markdown.contains("- Timestamp: `\(jsonNote.formattedTimestamp)`"))
    #expect(markdown.contains("- Service: `api`"))
    #expect(markdown.contains("- Tags: `Bug`, `SQL`"))
    #expect(markdown.contains("- Annotation: Investigate slow user lookup"))
    #expect(markdown.contains("```json"))
    #expect(markdown.contains("### Embedded SQL (`sql`)"))
    #expect(markdown.contains("### Runnable SQL (`sql`)"))
    #expect(markdown.contains("WHERE id = 42"))
    #expect(markdown.contains("### Surrounding Context (2 lines)"))
    #expect(markdown.contains("> [12:00:00.100] [api]"))
    #expect(markdown.contains("## Note 2: Job Query"))
    #expect(markdown.contains("- Origin: Scratchpad"))
    #expect(markdown.contains("WHERE id = 7"))

    // Launch path uses first note working directory and writes 0600 temp file
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-ai-notes-launch-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let launcher = SpyAIToolLauncher()
    launcher.installedTools = [
        ExternalToolApp(name: "Ghostty", bundleIdentifier: "com.mitchellh.ghostty", appBundlePath: "/Applications/Ghostty.app", kind: .terminal)
    ]
    let agent = InstalledAIAgentCLI(cli: .codex, executablePath: "/opt/homebrew/bin/codex")

    var copied: String?
    let result = AILogExportService.launchNotes(
        agent: agent,
        context: context,
        preferredTerminalBundleID: "com.mitchellh.ghostty",
        toolLauncher: launcher,
        tempDirectory: tempDir,
        clipboardWriter: { copied = $0 }
    )
    guard case let .launched(cli, terminalName, filePath) = result else {
        Issue.record("Expected launchNotes to succeed")
        return
    }
    #expect(cli == .codex)
    #expect(terminalName == "Ghostty")
    #expect(launcher.openedWorkspaces.first?.directoryPath == "/Users/dev/api-repo")
    #expect(copied == nil)

    #expect(URL(fileURLWithPath: filePath).lastPathComponent.hasPrefix("devsport-ai-logs-"))
    let attrs = try FileManager.default.attributesOfItem(atPath: filePath)
    #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
}

@Test func aiLogExportServiceIncludesAttributionImmediatelyAfterH1WhenEnabledAndOmitsWhenDisabled() {
    let service = AILogServiceMetadata(
        name: "acme-api",
        targetIdentifier: "PID 8080",
        command: "node api-server.mjs",
        workingDirectory: "/tmp/devsport-demo/acme-web",
        ports: [8080],
        branch: "feat/billing"
    )
    let entry = LogEntry(
        sequence: 1,
        source: .supervised,
        severity: .error,
        message: "TypeError: invalid id",
        targetID: "pid:8080",
        serviceLabel: "acme-api"
    )

    // 1. Logs bundle with attribution enabled (default)
    let enabledLogCtx = AILogExportContext(
        services: [service],
        visibleEntries: [entry],
        includeAttribution: true
    )
    let enabledLogMarkdown = AILogExportService.formatMarkdownBundle(enabledLogCtx)
    let enabledLogLines = enabledLogMarkdown.components(separatedBy: "\n")
    #expect(enabledLogLines.first == "# Devsport Log Context")
    #expect(enabledLogLines.count >= 2)
    #expect(enabledLogLines[1] == "<!-- Captured via Devsport Console (acme-api :8080, branch feat/billing) — https://devsport.app -->")
    #expect(enabledLogMarkdown.contains("- Branch: `feat/billing`"))

    // 2. Logs bundle with attribution disabled
    let disabledLogCtx = AILogExportContext(
        services: [service],
        visibleEntries: [entry],
        includeAttribution: false
    )
    let disabledLogMarkdown = AILogExportService.formatMarkdownBundle(disabledLogCtx)
    let disabledLogLines = disabledLogMarkdown.components(separatedBy: "\n")
    #expect(disabledLogLines.first == "# Devsport Log Context")
    #expect(disabledLogLines[1] == "")
    #expect(!disabledLogMarkdown.contains("<!-- Captured via Devsport Console"))

    // 3. Notes bundle with attribution enabled vs disabled
    let note = LogNoteEntry(
        entryTimestamp: Date(timeIntervalSince1970: 1_700_000_000),
        source: .supervised,
        severity: .error,
        message: "SELECT * FROM users;"
    )
    let enabledNotesMarkdown = AILogExportService.formatNotesMarkdownBundle(
        AINotesExportContext(notes: [note], services: [service], includeAttribution: true)
    )
    let enabledNotesLines = enabledNotesMarkdown.components(separatedBy: "\n")
    #expect(enabledNotesLines.first == "# Devsport Log Context")
    #expect(enabledNotesLines[1] == "<!-- Captured via Devsport Console (acme-api :8080, branch feat/billing) — https://devsport.app -->")

    let disabledNotesMarkdown = AILogExportService.formatNotesMarkdownBundle(
        AINotesExportContext(notes: [note], services: [service], includeAttribution: false)
    )
    let disabledNotesLines = disabledNotesMarkdown.components(separatedBy: "\n")
    #expect(disabledNotesLines.first == "# Devsport Log Context")
    #expect(disabledNotesLines[1] == "")
    #expect(!disabledNotesMarkdown.contains("<!-- Captured via Devsport Console"))
}
