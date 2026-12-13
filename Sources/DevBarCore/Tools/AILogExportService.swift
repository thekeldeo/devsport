import Foundation

public enum AIAgentCLI: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case claude
    case codex
    case gemini
    case opencode

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .gemini: return "Gemini CLI"
        case .opencode: return "OpenCode"
        }
    }

    public var executableName: String {
        rawValue
    }
}

public struct InstalledAIAgentCLI: Equatable, Hashable, Identifiable, Sendable {
    public var id: String { cli.rawValue }
    public var cli: AIAgentCLI
    public var executablePath: String

    public init(cli: AIAgentCLI, executablePath: String) {
        self.cli = cli
        self.executablePath = executablePath
    }
}

public struct AILogServiceMetadata: Equatable, Hashable, Sendable {
    public var name: String
    public var targetIdentifier: String
    public var command: String?
    public var workingDirectory: String?
    public var ports: [UInt16]

    public init(
        name: String,
        targetIdentifier: String,
        command: String? = nil,
        workingDirectory: String? = nil,
        ports: [UInt16] = []
    ) {
        self.name = name
        self.targetIdentifier = targetIdentifier
        self.command = command
        self.workingDirectory = workingDirectory
        self.ports = ports
    }
}

public struct AILogFilterSummary: Equatable, Hashable, Sendable {
    public var searchQuery: String
    public var searchMode: LogSearchMode
    public var sourceFilter: LogSourceFilter
    public var minimumSeverity: LogSeverity
    public var mutedServiceLabels: [String]

    public init(
        searchQuery: String = "",
        searchMode: LogSearchMode = .filter,
        sourceFilter: LogSourceFilter = .all,
        minimumSeverity: LogSeverity = .debug,
        mutedServiceLabels: [String] = []
    ) {
        self.searchQuery = searchQuery
        self.searchMode = searchMode
        self.sourceFilter = sourceFilter
        self.minimumSeverity = minimumSeverity
        self.mutedServiceLabels = mutedServiceLabels
    }
}

public struct AILogExportContext: Equatable, Sendable {
    public var services: [AILogServiceMetadata]
    public var filters: AILogFilterSummary
    public var visibleEntries: [LogEntry]
    public var selectedEntryIDs: Set<UInt64>
    public var exportedAt: Date

    public init(
        services: [AILogServiceMetadata],
        filters: AILogFilterSummary = AILogFilterSummary(),
        visibleEntries: [LogEntry],
        selectedEntryIDs: Set<UInt64> = [],
        exportedAt: Date = Date()
    ) {
        self.services = services
        self.filters = filters
        self.visibleEntries = visibleEntries
        self.selectedEntryIDs = selectedEntryIDs
        self.exportedAt = exportedAt
    }
}

public enum AILogLaunchResult: Equatable, Sendable {
    case launched(cli: AIAgentCLI, terminalName: String, filePath: String)
    case copiedFallback(reason: String, filePath: String?)
}

public enum AILogExportService {
    public static let maxUnselectedLines = 500

    public static func formatMarkdownBundle(_ context: AILogExportContext) -> String {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]

        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        timeFormatter.dateFormat = "HH:mm:ss.SSS"

        var lines: [String] = [
            "# DevBar Log Context",
            "",
            "- Exported At: \(isoFormatter.string(from: context.exportedAt))",
            ""
        ]

        lines.append("## Selected Services")
        if context.services.isEmpty {
            lines.append("- (none)")
        } else {
            for svc in context.services {
                lines.append("### \(svc.name)")
                lines.append("- Target: \(svc.targetIdentifier)")
                if let command = svc.command, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    lines.append("- Command: `\(command)`")
                }
                if let cwd = svc.workingDirectory, !cwd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    lines.append("- Working Directory: `\(cwd)`")
                }
                if !svc.ports.isEmpty {
                    let portList = svc.ports.map { ":\($0)" }.joined(separator: ", ")
                    lines.append("- Listening Ports: \(portList)")
                }
            }
        }
        lines.append("")

        lines.append("## Active Filters")
        let trimmedQuery = context.filters.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append("- Search: \(trimmedQuery.isEmpty ? "(none)" : "\"\(trimmedQuery)\" (\(context.filters.searchMode.displayName) mode)")")
        lines.append("- Source Filter: \(context.filters.sourceFilter.displayName)")
        lines.append("- Minimum Severity: \(context.filters.minimumSeverity.displayName)+")
        if !context.filters.mutedServiceLabels.isEmpty {
            lines.append("- Muted Services: \(context.filters.mutedServiceLabels.joined(separator: ", "))")
        }
        lines.append("")

        let selectedEntries: [LogEntry]
        let selectionDescription: String
        var truncationNotice: String?

        if !context.selectedEntryIDs.isEmpty {
            selectedEntries = context.visibleEntries.filter { context.selectedEntryIDs.contains($0.sequence) }
            selectionDescription = "Selected Rows (\(selectedEntries.count))"
        } else if context.visibleEntries.count > maxUnselectedLines {
            selectedEntries = Array(context.visibleEntries.suffix(maxUnselectedLines))
            selectionDescription = "Recent Visible Rows (\(selectedEntries.count) of \(context.visibleEntries.count))"
            truncationNotice = "_Note: Output truncated to the most recent \(maxUnselectedLines) of \(context.visibleEntries.count) visible log lines._"
        } else {
            selectedEntries = context.visibleEntries
            selectionDescription = "Visible Rows (\(selectedEntries.count))"
        }

        lines.append("## Logs (\(selectionDescription))")
        if let truncationNotice {
            lines.append(truncationNotice)
        }
        lines.append("")
        lines.append("```log")
        if selectedEntries.isEmpty {
            lines.append("(no matching log entries)")
        } else {
            let showServicePrefix = context.services.count > 1
            for entry in selectedEntries {
                let ts = timeFormatter.string(from: entry.timestamp)
                let svcPrefix = (showServicePrefix ? entry.serviceLabel.map { " [\($0)]" } : nil) ?? ""
                lines.append("[\(ts)]\(svcPrefix) [\(entry.source.shortBadgeLabel)] [\(entry.severity.displayName)] \(entry.message)")
            }
        }
        lines.append("```")

        return lines.joined(separator: "\n")
    }

    public static func writeTempMarkdownFile(
        _ markdown: String,
        in directory: URL = FileManager.default.temporaryDirectory
    ) throws -> URL {
        let filename = "devbar-ai-logs-\(UUID().uuidString).md"
        let fileURL = directory.appendingPathComponent(filename)
        try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: Int16(0o600))],
            ofItemAtPath: fileURL.path
        )
        return fileURL
    }

    public static func discoverInstalledCLIs(
        pathEnvironment: String? = ProcessInfo.processInfo.environment["PATH"],
        homeDirectory: String = NSHomeDirectory(),
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> [InstalledAIAgentCLI] {
        var searchDirs: [String] = []
        var seenDirs = Set<String>()

        func appendDir(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seenDirs.insert(trimmed).inserted else { return }
            searchDirs.append(trimmed)
        }

        if let pathEnvironment {
            for component in pathEnvironment.split(separator: ":") {
                appendDir(String(component))
            }
        }

        let standardDirs = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            (homeDirectory as NSString).appendingPathComponent(".local/bin"),
            (homeDirectory as NSString).appendingPathComponent(".npm-global/bin")
        ]
        for dir in standardDirs {
            appendDir(dir)
        }

        var discovered: [InstalledAIAgentCLI] = []
        for cli in AIAgentCLI.allCases {
            for dir in searchDirs {
                let candidate = (dir as NSString).appendingPathComponent(cli.executableName)
                if isExecutable(candidate) {
                    discovered.append(InstalledAIAgentCLI(cli: cli, executablePath: candidate))
                    break
                }
            }
        }
        return discovered
    }

    public static func buildCLILaunchCommand(
        agent: InstalledAIAgentCLI,
        markdownFilePath: String
    ) -> String {
        let prompt = "Analyze the logs in '\(markdownFilePath)'"
        return "\(shellSingleQuote(agent.executablePath)) \(shellSingleQuote(prompt))"
    }

    public static func launch(
        agent: InstalledAIAgentCLI,
        context: AILogExportContext,
        preferredTerminalBundleID: String?,
        toolLauncher: any ExternalToolLaunching,
        installedTools: [ExternalToolApp]? = nil,
        tempDirectory: URL = FileManager.default.temporaryDirectory,
        homeDirectory: String = NSHomeDirectory(),
        preparedMarkdown: String? = nil,
        clipboardWriter: (String) -> Void
    ) -> AILogLaunchResult {
        let markdown = preparedMarkdown ?? formatMarkdownBundle(context)

        let fileURL: URL
        do {
            fileURL = try writeTempMarkdownFile(markdown, in: tempDirectory)
        } catch {
            clipboardWriter(markdown)
            return .copiedFallback(
                reason: "Failed to write temporary log file (\(error.localizedDescription)). Copied AI bundle to clipboard instead.",
                filePath: nil
            )
        }

        let tools = installedTools ?? toolLauncher.discoverInstalledTools()
        guard let terminal = ExternalToolService.selectPreferredTool(
            kind: .terminal,
            preferredBundleID: preferredTerminalBundleID,
            installed: tools
        ) else {
            clipboardWriter(markdown)
            return .copiedFallback(
                reason: "No supported terminal app was found. Copied AI bundle to clipboard instead.",
                filePath: fileURL.path
            )
        }

        guard ExternalToolService.supportsLaunchCommand(for: terminal) else {
            clipboardWriter(markdown)
            return .copiedFallback(
                reason: "\(terminal.name) does not support direct CLI command launch. Copied AI bundle to clipboard instead.",
                filePath: fileURL.path
            )
        }

        let workingDir = context.services
            .compactMap { $0.workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
            ?? homeDirectory

        let command = buildCLILaunchCommand(agent: agent, markdownFilePath: fileURL.path)
        do {
            try toolLauncher.openWorkspace(directoryPath: workingDir, with: terminal, command: command)
            return .launched(cli: agent.cli, terminalName: terminal.name, filePath: fileURL.path)
        } catch {
            clipboardWriter(markdown)
            return .copiedFallback(
                reason: "Unable to launch \(agent.cli.displayName) in \(terminal.name) (\(error.localizedDescription)). Copied AI bundle to clipboard instead.",
                filePath: fileURL.path
            )
        }
    }

    private static func shellSingleQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
