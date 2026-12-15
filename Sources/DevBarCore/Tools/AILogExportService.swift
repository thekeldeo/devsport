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
    public var branch: String?

    public init(
        name: String,
        targetIdentifier: String,
        command: String? = nil,
        workingDirectory: String? = nil,
        ports: [UInt16] = [],
        branch: String? = nil
    ) {
        self.name = name
        self.targetIdentifier = targetIdentifier
        self.command = command
        self.workingDirectory = workingDirectory
        self.ports = ports
        self.branch = branch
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
    public var includeAttribution: Bool

    public init(
        services: [AILogServiceMetadata],
        filters: AILogFilterSummary = AILogFilterSummary(),
        visibleEntries: [LogEntry],
        selectedEntryIDs: Set<UInt64> = [],
        exportedAt: Date = Date(),
        includeAttribution: Bool = true
    ) {
        self.services = services
        self.filters = filters
        self.visibleEntries = visibleEntries
        self.selectedEntryIDs = selectedEntryIDs
        self.exportedAt = exportedAt
        self.includeAttribution = includeAttribution
    }
}

public struct AINotesFilterSummary: Equatable, Hashable, Sendable {
    public var searchQuery: String
    public var serviceFilter: String?
    public var payloadFilter: LogNotePayloadFilter
    public var severityFilter: LogSeverity?
    public var tagFilter: String?

    public init(
        searchQuery: String = "",
        serviceFilter: String? = nil,
        payloadFilter: LogNotePayloadFilter = .all,
        severityFilter: LogSeverity? = nil,
        tagFilter: String? = nil
    ) {
        self.searchQuery = searchQuery
        self.serviceFilter = serviceFilter
        self.payloadFilter = payloadFilter
        self.severityFilter = severityFilter
        self.tagFilter = tagFilter
    }
}

public struct AINotesExportContext: Equatable, Sendable {
    public var notes: [LogNoteEntry]
    public var services: [AILogServiceMetadata]
    public var structuredByNoteID: [UUID: LogNoteStructuredContent]
    public var runnableSQLByNoteID: [UUID: String]
    public var embeddedRunnableSQLByNoteID: [UUID: [Int: String]]
    public var filters: AINotesFilterSummary
    public var fallbackWorkingDirectory: String?
    public var exportedAt: Date
    public var includeAttribution: Bool

    public init(
        notes: [LogNoteEntry],
        services: [AILogServiceMetadata] = [],
        structuredByNoteID: [UUID: LogNoteStructuredContent] = [:],
        runnableSQLByNoteID: [UUID: String] = [:],
        embeddedRunnableSQLByNoteID: [UUID: [Int: String]] = [:],
        filters: AINotesFilterSummary = AINotesFilterSummary(),
        fallbackWorkingDirectory: String? = nil,
        exportedAt: Date = Date(),
        includeAttribution: Bool = true
    ) {
        self.notes = notes
        self.services = services
        self.structuredByNoteID = structuredByNoteID
        self.runnableSQLByNoteID = runnableSQLByNoteID
        self.embeddedRunnableSQLByNoteID = embeddedRunnableSQLByNoteID
        self.filters = filters
        self.fallbackWorkingDirectory = fallbackWorkingDirectory
        self.exportedAt = exportedAt
        self.includeAttribution = includeAttribution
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
            "# Devsport Log Context"
        ]
        if context.includeAttribution {
            lines.append(logAttributionComment(for: context.services))
        }
        lines.append(contentsOf: [
            "",
            "- Exported At: \(isoFormatter.string(from: context.exportedAt))",
            ""
        ])

        lines.append("## Selected Services")
        if context.services.isEmpty {
            lines.append("- (none)")
        } else {
            for svc in context.services {
                lines.append("### \(svc.name)")
                lines.append("- Target: \(svc.targetIdentifier)")
                if let branch = svc.branch?.trimmingCharacters(in: .whitespacesAndNewlines), !branch.isEmpty {
                    lines.append("- Branch: `\(branch)`")
                }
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

    public static func formatNotesMarkdownBundle(_ context: AINotesExportContext) -> String {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]

        var lines: [String] = [
            "# Devsport Log Context"
        ]
        if context.includeAttribution {
            lines.append(logAttributionComment(for: context.services))
        }
        lines.append(contentsOf: [
            "",
            "- Exported At: \(isoFormatter.string(from: context.exportedAt))"
        ])

        let trimmedQuery = context.filters.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var filterParts: [String] = []
        if !trimmedQuery.isEmpty { filterParts.append("Search: \"\(trimmedQuery)\"") }
        if let svc = context.filters.serviceFilter { filterParts.append("Service: \(svc)") }
        if context.filters.payloadFilter != .all { filterParts.append("Kind: \(context.filters.payloadFilter.displayName)") }
        if let sev = context.filters.severityFilter { filterParts.append("Severity: \(sev.displayName)+") }
        if let tag = context.filters.tagFilter { filterParts.append("Tag: \(tag)") }
        if !filterParts.isEmpty {
            lines.append("- Active Filters: \(filterParts.joined(separator: " | "))")
        }
        lines.append("")

        lines.append("## Selected Services")
        if context.services.isEmpty {
            lines.append("- (none)")
        } else {
            for svc in context.services {
                lines.append("### \(svc.name)")
                lines.append("- Target: \(svc.targetIdentifier)")
                if let branch = svc.branch?.trimmingCharacters(in: .whitespacesAndNewlines), !branch.isEmpty {
                    lines.append("- Branch: `\(branch)`")
                }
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

        if context.notes.isEmpty {
            lines.append("_No matching notes._")
            return lines.joined(separator: "\n")
        }

        if context.notes.count == 1,
           let single = context.notes.first,
           single.origin == .scratchpad,
           (single.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
           single.tags.isEmpty,
           single.annotation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           single.contextLines.isEmpty,
           context.structuredByNoteID[single.id] == nil,
           LogNoteStructuredContent.parse(single.message) == nil {
            let lineCount = single.message.components(separatedBy: .newlines).count
            lines.append("## Notes (\(lineCount) lines)")
            lines.append("")
            lines.append(contentsOf: fencedCodeBlock(language: "log", content: single.message))
            return lines.joined(separator: "\n")
        }

        for (index, note) in context.notes.enumerated() {
            let trimmedTitle = note.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let headingLabel: String
            if !trimmedTitle.isEmpty {
                headingLabel = trimmedTitle
            } else if let service = note.serviceLabel, !service.isEmpty {
                headingLabel = "\(service) (\(note.formattedTimestamp))"
            } else if note.origin == .scratchpad {
                headingLabel = "Scratchpad Note (\(note.formattedTimestamp))"
            } else {
                headingLabel = "\(note.source.displayName) (\(note.formattedTimestamp))"
            }

            lines.append("## Note \(index + 1): \(headingLabel)")
            lines.append("")
            lines.append("- Timestamp: `\(note.formattedTimestamp)`")
            if note.origin == .scratchpad {
                lines.append("- Origin: Scratchpad")
            }
            if let service = note.serviceLabel, !service.isEmpty {
                lines.append("- Service: `\(service)`")
            }
            lines.append("- Source: \(note.source.displayName)")
            lines.append("- Severity: \(note.severity.displayName)")
            if let subsystem = note.subsystem, !subsystem.isEmpty {
                let categorySuffix = note.category.map { ":\($0)" } ?? ""
                lines.append("- Subsystem: `\(subsystem)\(categorySuffix)`")
            }
            if !note.tags.isEmpty {
                lines.append("- Tags: \(note.tags.map { "`\($0)`" }.joined(separator: ", "))")
            }
            let trimmedAnnotation = note.annotation.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedAnnotation.isEmpty {
                lines.append("- Annotation: \(trimmedAnnotation)")
            }
            lines.append("")

            let structured = context.structuredByNoteID[note.id] ?? LogNoteStructuredContent.parse(note.message)
            if let structured {
                let parsed = structured.parsed
                let messagePrefix = note.message.trimmingCharacters(in: .whitespacesAndNewlines)
                if messagePrefix != parsed.rawPayload.trimmingCharacters(in: .whitespacesAndNewlines) {
                    lines.append(contentsOf: fencedCodeBlock(language: "log", content: note.message))
                    lines.append("")
                }

                switch parsed.kind {
                case .json:
                    let jsonText = (note.expandNestedJSON ? structured.nestedJSON?.formatted : nil)
                        ?? parsed.formattedPayload
                    lines.append(contentsOf: fencedCodeBlock(language: "json", content: jsonText))
                    lines.append("")

                    let sqlFields = parsed.embeddedSQLFields
                    for (fieldIdx, field) in sqlFields.enumerated() {
                        lines.append("### Embedded SQL (`\(field.keyPath)`)")
                        lines.append("")
                        lines.append(contentsOf: fencedCodeBlock(language: "sql", content: field.formattedPayload))
                        lines.append("")

                        let runnable = context.embeddedRunnableSQLByNoteID[note.id]?[fieldIdx]
                            ?? SQLParameterBinder.bind(
                                sql: field.rawPayload,
                                inJSONMessage: parsed.rawPayload,
                                keyPath: field.keyPath
                            )?.formattedSQL
                        if let runnable {
                            lines.append("### Runnable SQL (`\(field.keyPath)`)")
                            lines.append("")
                            lines.append(contentsOf: fencedCodeBlock(language: "sql", content: runnable))
                            lines.append("")
                        }
                    }

                case .sql:
                    lines.append(contentsOf: fencedCodeBlock(language: "sql", content: parsed.formattedPayload))
                    lines.append("")
                    let runnable = context.runnableSQLByNoteID[note.id]
                        ?? SQLParameterBinder.bindInline(sql: parsed.rawPayload, inMessage: note.message)?.formattedSQL
                    if let runnable {
                        lines.append("### Runnable SQL")
                        lines.append("")
                        lines.append(contentsOf: fencedCodeBlock(language: "sql", content: runnable))
                        lines.append("")
                    }
                }
            } else {
                lines.append(contentsOf: fencedCodeBlock(language: "log", content: note.message))
                lines.append("")
            }

            if !note.contextLines.isEmpty {
                lines.append("### Surrounding Context (\(note.contextLines.count) lines)")
                lines.append("")
                let contextBlock = note.contextLines.map { ctx in
                    let marker = ctx.isPrimary ? "> " : "  "
                    let svc = ctx.serviceLabel.map { " [\($0)]" } ?? ""
                    return "\(marker)[\(ctx.formattedTimestamp)]\(svc) [\(ctx.source.shortBadgeLabel)] [\(ctx.severity.displayName)] \(ctx.message)"
                }.joined(separator: "\n")
                lines.append(contentsOf: fencedCodeBlock(language: "log", content: contextBlock))
                lines.append("")
            }
        }

        while lines.last == "" {
            lines.removeLast()
        }
        return lines.joined(separator: "\n")
    }

    private static func logAttributionComment(for services: [AILogServiceMetadata]) -> String {
        guard !services.isEmpty else {
            return "<!-- Captured via Devsport Console — https://devsport.app -->"
        }
        let summaryParts = services.map { svc -> String in
            var part = svc.name
            if !svc.ports.isEmpty {
                let portList = svc.ports.map { ":\($0)" }.joined(separator: ",")
                part += " \(portList)"
            }
            if let branch = svc.branch?.trimmingCharacters(in: .whitespacesAndNewlines), !branch.isEmpty {
                part += ", branch \(branch)"
            }
            return part.replacingOccurrences(of: "-->", with: "->")
        }
        let summary = summaryParts.joined(separator: "; ")
        return "<!-- Captured via Devsport Console (\(summary)) — https://devsport.app -->"
    }

    private static func fencedCodeBlock(language: String, content: String) -> [String] {
        let fence = content.contains("```") ? "````" : "```"
        return ["\(fence)\(language)", content, fence]
    }

    public static func writeTempMarkdownFile(
        _ markdown: String,
        in directory: URL = FileManager.default.temporaryDirectory
    ) throws -> URL {
        let filename = "devsport-ai-logs-\(UUID().uuidString).md"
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
        markdownFilePath: String,
        promptNoun: String = "logs"
    ) -> String {
        let prompt = "Analyze the \(promptNoun) in '\(markdownFilePath)'"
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
        let workingDir = context.services
            .compactMap { $0.workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
            ?? homeDirectory
        return launch(
            agent: agent,
            markdown: markdown,
            workingDirectory: workingDir,
            preferredTerminalBundleID: preferredTerminalBundleID,
            toolLauncher: toolLauncher,
            installedTools: installedTools,
            tempDirectory: tempDirectory,
            homeDirectory: homeDirectory,
            promptNoun: "logs",
            clipboardWriter: clipboardWriter
        )
    }

    public static func launchNotes(
        agent: InstalledAIAgentCLI,
        context: AINotesExportContext,
        preferredTerminalBundleID: String?,
        toolLauncher: any ExternalToolLaunching,
        installedTools: [ExternalToolApp]? = nil,
        tempDirectory: URL = FileManager.default.temporaryDirectory,
        homeDirectory: String = NSHomeDirectory(),
        preparedMarkdown: String? = nil,
        clipboardWriter: (String) -> Void
    ) -> AILogLaunchResult {
        let markdown = preparedMarkdown ?? formatNotesMarkdownBundle(context)
        let workingDir = context.notes
            .compactMap { $0.workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
            ?? context.fallbackWorkingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? homeDirectory
        return launch(
            agent: agent,
            markdown: markdown,
            workingDirectory: workingDir,
            preferredTerminalBundleID: preferredTerminalBundleID,
            toolLauncher: toolLauncher,
            installedTools: installedTools,
            tempDirectory: tempDirectory,
            homeDirectory: homeDirectory,
            promptNoun: "console notes",
            clipboardWriter: clipboardWriter
        )
    }

    public static func launch(
        agent: InstalledAIAgentCLI,
        markdown: String,
        workingDirectory: String?,
        preferredTerminalBundleID: String?,
        toolLauncher: any ExternalToolLaunching,
        installedTools: [ExternalToolApp]? = nil,
        tempDirectory: URL = FileManager.default.temporaryDirectory,
        homeDirectory: String = NSHomeDirectory(),
        promptNoun: String = "logs",
        clipboardWriter: (String) -> Void
    ) -> AILogLaunchResult {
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

        let resolvedWorkingDir = workingDirectory?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty ?? homeDirectory

        let command = buildCLILaunchCommand(agent: agent, markdownFilePath: fileURL.path, promptNoun: promptNoun)
        do {
            try toolLauncher.openWorkspace(directoryPath: resolvedWorkingDir, with: terminal, command: command)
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

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
