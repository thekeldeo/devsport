import CoreTransferable
import Darwin
import Foundation
import UniformTypeIdentifiers

public struct ProcessOpenFile: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, Equatable, Hashable, Sendable {
        case regularFile
        case characterDevice
        case pipe
        case socket
        case other
    }

    public var fd: Int32
    public var kind: Kind
    public var path: String
    public var openFlags: UInt32
    public var stMode: UInt16

    public init(
        fd: Int32,
        kind: Kind,
        path: String,
        openFlags: UInt32 = 0,
        stMode: UInt16 = 0
    ) {
        self.fd = fd
        self.kind = kind
        self.path = path
        self.openFlags = openFlags
        self.stMode = stMode
    }
}

public enum StandardStreamAttachment: Equatable, Hashable, Sendable {
    case regularFile(path: String)
    case tty(path: String)
    case nullDevice
    case pipeOrSocket
    case other(description: String)
    case unavailable

    public var ttyPath: String? {
        if case let .tty(path) = self {
            return path
        }
        return nil
    }

    public var regularFilePath: String? {
        if case let .regularFile(path) = self {
            return path
        }
        return nil
    }

    public var displayDescription: String {
        switch self {
        case let .regularFile(path):
            return path
        case let .tty(path):
            return path
        case .nullDevice:
            return "/dev/null"
        case .pipeOrSocket:
            return "pipe/socket"
        case let .other(description):
            return description
        case .unavailable:
            return "unavailable"
        }
    }

    public static func classify(_ openFile: ProcessOpenFile?) -> StandardStreamAttachment {
        guard let openFile else { return .unavailable }
        let trimmedPath = openFile.path.trimmingCharacters(in: .whitespacesAndNewlines)

        switch openFile.kind {
        case .regularFile:
            if !trimmedPath.isEmpty {
                return .regularFile(path: trimmedPath)
            }
            return .other(description: "regular file")

        case .characterDevice:
            if trimmedPath == "/dev/null" {
                return .nullDevice
            }
            if trimmedPath.hasPrefix("/dev/ttys") || trimmedPath.hasPrefix("/dev/tty") {
                return .tty(path: trimmedPath)
            }
            return .other(description: trimmedPath.isEmpty ? "character device" : trimmedPath)

        case .pipe, .socket:
            return .pipeOrSocket

        case .other:
            if trimmedPath == "/dev/null" {
                return .nullDevice
            }
            if trimmedPath.hasPrefix("/dev/ttys") || trimmedPath.hasPrefix("/dev/tty") {
                return .tty(path: trimmedPath)
            }
            return .other(description: trimmedPath.isEmpty ? "other" : trimmedPath)
        }
    }
}

public struct ProcessLogDescriptorInspection: Equatable, Sendable {
    public var stdout: StandardStreamAttachment
    public var stderr: StandardStreamAttachment
    public var attachedTTYPath: String?
    public var readableLogFilePaths: [String]

    public init(
        stdout: StandardStreamAttachment = .unavailable,
        stderr: StandardStreamAttachment = .unavailable,
        attachedTTYPath: String? = nil,
        readableLogFilePaths: [String] = []
    ) {
        self.stdout = stdout
        self.stderr = stderr
        self.attachedTTYPath = attachedTTYPath
        self.readableLogFilePaths = readableLogFilePaths
    }

    public static func inspect(
        openFiles: [ProcessOpenFile],
        isReadable: (String) -> Bool = { FileManager.default.isReadableFile(atPath: $0) }
    ) -> ProcessLogDescriptorInspection {
        let fd1 = openFiles.first { $0.fd == STDOUT_FILENO }
        let fd2 = openFiles.first { $0.fd == STDERR_FILENO }

        let stdoutAttachment = StandardStreamAttachment.classify(fd1)
        let stderrAttachment = StandardStreamAttachment.classify(fd2)
        let attachedTTY = stdoutAttachment.ttyPath ?? stderrAttachment.ttyPath

        var seenCanonical = Set<String>()
        var logPaths: [String] = []

        func addIfReadable(_ rawPath: String) {
            let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, isReadable(trimmed) else { return }
            let canonical = CanonicalPath.resolve(trimmed)
            if seenCanonical.insert(canonical).inserted {
                logPaths.append(trimmed)
            }
        }

        if let p1 = stdoutAttachment.regularFilePath {
            addIfReadable(p1)
        }
        if let p2 = stderrAttachment.regularFilePath {
            addIfReadable(p2)
        }

        for file in openFiles where file.kind == .regularFile {
            if isLogFilePath(file.path) {
                addIfReadable(file.path)
            }
        }

        return ProcessLogDescriptorInspection(
            stdout: stdoutAttachment,
            stderr: stderrAttachment,
            attachedTTYPath: attachedTTY,
            readableLogFilePaths: logPaths
        )
    }

    public static func isLogFilePath(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.hasSuffix(".log")
            || lower.contains("/logs/")
            || lower.hasPrefix("/var/log/")
            || lower.hasPrefix("/private/var/log/")
    }
}

public struct SystemProcess: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: Int32 { pid }
    public var pid: Int32
    public var ppid: Int32
    public var pgid: Int32
    public var uid: UInt32
    public var name: String
    public var executablePath: String?
    public var commandLine: String?
    public var workingDirectory: String?
    public var cpuPercent: Double
    public var memoryBytes: UInt64
    public var listeningPorts: [UInt16]
    public var isSupervised: Bool

    public init(
        pid: Int32,
        ppid: Int32 = 0,
        pgid: Int32 = 0,
        uid: UInt32 = 0,
        name: String,
        executablePath: String? = nil,
        commandLine: String? = nil,
        workingDirectory: String? = nil,
        cpuPercent: Double = 0,
        memoryBytes: UInt64 = 0,
        listeningPorts: [UInt16] = [],
        isSupervised: Bool = false
    ) {
        self.pid = pid
        self.ppid = ppid
        self.pgid = pgid
        self.uid = uid
        self.name = name
        self.executablePath = executablePath
        self.commandLine = commandLine
        self.workingDirectory = workingDirectory
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.listeningPorts = Array(Set(listeningPorts)).sorted()
        self.isSupervised = isSupervised
    }

    public var formattedMemory: String {
        let mb = Double(memoryBytes) / (1024.0 * 1024.0)
        if mb >= 1024.0 {
            return String(format: "%.1f GB", mb / 1024.0)
        }
        return String(format: "%.0f MB", max(mb, 0))
    }

    public var formattedCPU: String {
        String(format: "%.1f%%", max(cpuPercent, 0))
    }

    public func isOwnedByCurrentUser(_ currentUID: UInt32 = getuid()) -> Bool {
        uid == currentUID
    }

    public func ownerLabel(currentUID: UInt32 = getuid()) -> String {
        if uid == 0 {
            return "root (0)"
        }
        if uid == currentUID {
            return "user (\(uid))"
        }
        return "uid \(uid)"
    }
}

public enum ConsoleTarget: Codable, Equatable, Hashable, Identifiable, Sendable {
    case hostProcess(pid: Int32)
    case container(containerID: String, projectName: String, serviceName: String)

    public var id: String {
        switch self {
        case let .hostProcess(pid):
            return "pid:\(pid)"
        case let .container(containerID, _, _):
            return "container:\(containerID)"
        }
    }

    public var pid: Int32? {
        if case let .hostProcess(pid) = self {
            return pid
        }
        return nil
    }

    public var containerID: String? {
        if case let .container(containerID, _, _) = self {
            return containerID
        }
        return nil
    }

    public var sidebarItem: ConsoleSidebarItem {
        switch self {
        case let .hostProcess(pid):
            return .hostProcess(pid: pid)
        case let .container(containerID, projectName, serviceName):
            return .container(containerID: containerID, projectName: projectName, serviceName: serviceName)
        }
    }
}

/// Unified selection item in the Desktop App Console sidebar across Saved Projects, live host processes, and containers.
public enum ConsoleSidebarItem: Codable, Equatable, Hashable, Identifiable, Sendable {
    case savedProcess(projectID: UUID, processID: UUID)
    case hostProcess(pid: Int32)
    case container(containerID: String, projectName: String, serviceName: String)

    public var id: String {
        switch self {
        case let .savedProcess(projectID, processID):
            return "saved:\(projectID.uuidString):\(processID.uuidString)"
        case let .hostProcess(pid):
            return "pid:\(pid)"
        case let .container(containerID, _, _):
            return "container:\(containerID)"
        }
    }

    public var consoleTarget: ConsoleTarget? {
        switch self {
        case .savedProcess:
            return nil
        case let .hostProcess(pid):
            return .hostProcess(pid: pid)
        case let .container(containerID, projectName, serviceName):
            return .container(containerID: containerID, projectName: projectName, serviceName: serviceName)
        }
    }

    public var savedProcessIDs: (projectID: UUID, processID: UUID)? {
        if case let .savedProcess(projectID, processID) = self {
            return (projectID, processID)
        }
        return nil
    }

    public var hostPID: Int32? {
        if case let .hostProcess(pid) = self {
            return pid
        }
        return nil
    }
}

/// Transferable payload for in-app drag-and-drop of one or more sidebar items.
public struct ConsoleDragPayload: Codable, Equatable, Hashable, Transferable, Sendable {
    public var items: [ConsoleSidebarItem]

    public init(items: [ConsoleSidebarItem]) {
        self.items = items
    }

    public static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

/// Persistent rule for hiding live host processes or Docker containers from the Console sidebar without terminating them.
public enum IgnoredProcessRule: Codable, Equatable, Hashable, Identifiable, Sendable {
    case hostProcess(processName: String, commandLine: String?, workingDirectory: String?)
    case container(projectName: String, serviceName: String)

    public var id: String {
        switch self {
        case let .hostProcess(processName, commandLine, workingDirectory):
            let name = Self.normalizeName(processName)
            let dir = PortHistoryItem.normalizeWorkingDirectory(workingDirectory) ?? ""
            let cmd = PortHistoryItem.normalizeCommand(commandLine) ?? ""
            return "host::\(name)::\(dir)::\(cmd)"
        case let .container(projectName, serviceName):
            let proj = Self.normalizeName(projectName)
            let svc = Self.normalizeName(serviceName)
            return "container::\(proj)::\(svc)"
        }
    }

    public var isContainer: Bool {
        if case .container = self { return true }
        return false
    }

    public var displayTitle: String {
        switch self {
        case let .hostProcess(processName, _, _):
            return Self.normalizeName(processName)
        case let .container(projectName, serviceName):
            return "\(Self.normalizeName(projectName)) / \(Self.normalizeName(serviceName))"
        }
    }

    public var displaySubtitle: String? {
        switch self {
        case let .hostProcess(_, commandLine, workingDirectory):
            let dir = PortHistoryItem.normalizeWorkingDirectory(workingDirectory)
            let cmd = PortHistoryItem.normalizeCommand(commandLine)
            let parts = [dir, cmd].compactMap { value -> String? in
                guard let value, !value.isEmpty else { return nil }
                return value
            }
            return parts.isEmpty ? "Matches process name only" : parts.joined(separator: " • ")
        case .container:
            return "Docker Compose container"
        }
    }

    public static func from(process: SystemProcess) -> IgnoredProcessRule {
        let name = normalizeName(process.name)
        let cmd = PortHistoryItem.normalizeCommand(process.commandLine ?? process.executablePath)
        let dir = PortHistoryItem.normalizeWorkingDirectory(process.workingDirectory)
        return .hostProcess(processName: name, commandLine: cmd, workingDirectory: dir)
    }

    public static func from(containerProjectName: String, serviceName: String) -> IgnoredProcessRule {
        .container(
            projectName: normalizeName(containerProjectName),
            serviceName: normalizeName(serviceName)
        )
    }

    public func matches(_ process: SystemProcess) -> Bool {
        matchesHostProcess(
            name: process.name,
            commandLine: process.commandLine ?? process.executablePath,
            workingDirectory: process.workingDirectory
        )
    }

    public func matchesHostProcess(
        name: String,
        commandLine: String?,
        workingDirectory: String?
    ) -> Bool {
        switch self {
        case let .hostProcess(ruleProcessName, ruleCommandLine, ruleWorkingDirectory):
            let ruleName = Self.normalizeName(ruleProcessName)
            let procName = Self.normalizeName(name)
            guard !ruleName.isEmpty, ruleName == procName else {
                return false
            }

            let ruleDir = PortHistoryItem.normalizeWorkingDirectory(ruleWorkingDirectory)
            let ruleCmd = PortHistoryItem.normalizeCommand(ruleCommandLine)

            // Only fall back to process-name-only matching when both workingDirectory and commandLine are empty.
            if ruleDir == nil && ruleCmd == nil {
                return true
            }

            let procDir = PortHistoryItem.normalizeWorkingDirectory(workingDirectory)
            let procCmd = PortHistoryItem.normalizeCommand(commandLine)
            return procDir == ruleDir && procCmd == ruleCmd

        case .container:
            return false
        }
    }

    public func matches(containerProjectName: String, serviceName: String) -> Bool {
        switch self {
        case .hostProcess:
            return false
        case let .container(ruleProject, ruleService):
            return Self.normalizeName(ruleProject) == Self.normalizeName(containerProjectName)
                && Self.normalizeName(ruleService) == Self.normalizeName(serviceName)
        }
    }

    public func matches(_ container: ConsoleSidebarContainerItem) -> Bool {
        matches(containerProjectName: container.projectName, serviceName: container.serviceName)
    }

    public static func normalizeName(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum ConsoleDetailTab: String, CaseIterable, Equatable, Hashable, Sendable {
    case logs
    case notes

    public var displayName: String {
        switch self {
        case .logs: return "Logs"
        case .notes: return "Notes"
        }
    }
}

public enum LogNoteOriginKind: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case logEntry
    case scratchpad

    public var displayName: String {
        switch self {
        case .logEntry: return "Log"
        case .scratchpad: return "Scratchpad"
        }
    }
}

public enum LogNotePayloadFilter: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case all
    case json
    case sql
    case plain
    case scratchpad

    public var displayName: String {
        switch self {
        case .all: return "All"
        case .json: return "JSON"
        case .sql: return "SQL"
        case .plain: return "Plain"
        case .scratchpad: return "Scratchpad"
        }
    }
}

public struct LogNoteContextLine: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let formattedTimestamp: String
    public let serviceLabel: String?
    public let source: LogSourceKind
    public let severity: LogSeverity
    public let message: String
    public let isPrimary: Bool

    public init(
        id: UUID = UUID(),
        formattedTimestamp: String,
        serviceLabel: String? = nil,
        source: LogSourceKind,
        severity: LogSeverity = .default,
        message: String,
        isPrimary: Bool = false
    ) {
        self.id = id
        self.formattedTimestamp = formattedTimestamp
        self.serviceLabel = serviceLabel
        self.source = source
        self.severity = severity
        self.message = message
        self.isPrimary = isPrimary
    }

    public init(
        id: UUID = UUID(),
        entry: LogEntry,
        isPrimary: Bool = false,
        serviceLabel: String? = nil
    ) {
        self.init(
            id: id,
            formattedTimestamp: entry.formattedTimestamp,
            serviceLabel: serviceLabel ?? entry.serviceLabel,
            source: entry.source,
            severity: entry.severity,
            message: entry.message,
            isPrimary: isPrimary
        )
    }
}

public struct FormattedStructuredPayload: Equatable, Hashable, Sendable {
    public var formatted: String
    public var tokens: [StructuredToken]

    public init(formatted: String, tokens: [StructuredToken]) {
        self.formatted = formatted
        self.tokens = tokens
    }
}

public struct LogNoteStructuredContent: Equatable, Hashable, Sendable {
    public var parsed: ParsedStructuredLogContent
    public var nestedJSON: FormattedStructuredPayload?

    public init(
        parsed: ParsedStructuredLogContent,
        nestedJSON: FormattedStructuredPayload? = nil
    ) {
        self.parsed = parsed
        self.nestedJSON = nestedJSON
    }

    public static func parse(_ message: String) -> LogNoteStructuredContent? {
        guard let parsed = LogStructuredContentParser.parse(message) else {
            return nil
        }
        let nestedJSON: FormattedStructuredPayload?
        if parsed.kind == .json && parsed.hasEmbeddedJSON,
           let expanded = LogStructuredContentParser.formatJSONWithExpandedNestedStrings(parsed.rawPayload) {
            nestedJSON = FormattedStructuredPayload(
                formatted: expanded.formatted,
                tokens: expanded.tokens
            )
        } else {
            nestedJSON = nil
        }
        return LogNoteStructuredContent(parsed: parsed, nestedJSON: nestedJSON)
    }
}

public struct LogNotePreparedAnalysis: Equatable, Hashable, Sendable {
    public var message: String
    public var workingDirectory: String?
    public var structured: LogNoteStructuredContent?
    public var runnableSQL: String?
    public var embeddedRunnableSQL: [Int: String]
    public var insights: LogNoteDeveloperInsights

    public init(
        message: String,
        workingDirectory: String? = nil,
        structured: LogNoteStructuredContent? = nil,
        runnableSQL: String? = nil,
        embeddedRunnableSQL: [Int: String] = [:],
        insights: LogNoteDeveloperInsights = .empty
    ) {
        self.message = message
        self.workingDirectory = workingDirectory
        self.structured = structured
        self.runnableSQL = runnableSQL
        self.embeddedRunnableSQL = embeddedRunnableSQL
        self.insights = insights
    }

    public static func analyze(
        note: LogNoteEntry,
        referenceDate: Date = Date(),
        timeZone: TimeZone = .current
    ) -> LogNotePreparedAnalysis {
        let structured = LogNoteStructuredContent.parse(note.message)
        var runnableSQL: String?
        var embeddedRunnableSQL: [Int: String] = [:]

        if let structured {
            switch structured.parsed.kind {
            case .sql:
                runnableSQL = SQLParameterBinder.bindInline(
                    sql: structured.parsed.rawPayload,
                    inMessage: note.message
                )?.formattedSQL
            case .json:
                for (index, field) in structured.parsed.embeddedSQLFields.enumerated() {
                    if let bound = SQLParameterBinder.bind(
                        sql: field.rawPayload,
                        inJSONMessage: structured.parsed.rawPayload,
                        keyPath: field.keyPath
                    ) ?? SQLParameterBinder.bindInline(
                        sql: field.rawPayload,
                        inMessage: note.message
                    ) {
                        embeddedRunnableSQL[index] = bound.formattedSQL
                    }
                }
            }
        }

        let insights = LogNoteValueDecoder.analyze(
            message: note.message,
            workingDirectory: note.workingDirectory,
            referenceDate: referenceDate,
            timeZone: timeZone
        )

        return LogNotePreparedAnalysis(
            message: note.message,
            workingDirectory: note.workingDirectory,
            structured: structured,
            runnableSQL: runnableSQL,
            embeddedRunnableSQL: embeddedRunnableSQL,
            insights: insights
        )
    }
}

public struct LogNoteEntry: Identifiable, Codable, Equatable, Hashable, Sendable {
    public static let presetTags = ["Bug", "Slow", "Before", "After", "Auth", "SQL"]

    public let id: UUID
    public let capturedAt: Date
    public let entryTimestamp: Date
    public let formattedTimestamp: String
    public let source: LogSourceKind
    public let severity: LogSeverity
    public let subsystem: String?
    public let category: String?
    public var message: String
    public let targetID: String?
    public let serviceLabel: String?
    public let serviceColorIndex: Int?
    public var annotation: String
    public var expandNestedJSON: Bool
    public var origin: LogNoteOriginKind
    public var title: String?
    public var tags: [String]
    public var isCollapsed: Bool
    public var contextLines: [LogNoteContextLine]
    public var workingDirectory: String?
    public let sourceSessionID: UUID?
    public let sourceClearEpoch: UInt64
    public let sourceSequence: UInt64?

    private enum CodingKeys: String, CodingKey {
        case id
        case capturedAt
        case entryTimestamp
        case formattedTimestamp
        case source
        case severity
        case subsystem
        case category
        case message
        case targetID
        case serviceLabel
        case serviceColorIndex
        case annotation
        case expandNestedJSON
        case origin
        case title
        case tags
        case isCollapsed
        case contextLines
        case workingDirectory
    }

    public init(
        id: UUID = UUID(),
        capturedAt: Date = Date(),
        entryTimestamp: Date,
        formattedTimestamp: String? = nil,
        source: LogSourceKind,
        severity: LogSeverity = .default,
        subsystem: String? = nil,
        category: String? = nil,
        message: String,
        targetID: String? = nil,
        serviceLabel: String? = nil,
        serviceColorIndex: Int? = nil,
        annotation: String = "",
        expandNestedJSON: Bool = true,
        origin: LogNoteOriginKind = .logEntry,
        title: String? = nil,
        tags: [String] = [],
        isCollapsed: Bool = false,
        contextLines: [LogNoteContextLine] = [],
        workingDirectory: String? = nil,
        sourceSessionID: UUID? = nil,
        sourceClearEpoch: UInt64 = 0,
        sourceSequence: UInt64? = nil
    ) {
        self.id = id
        self.capturedAt = capturedAt
        self.entryTimestamp = entryTimestamp
        self.formattedTimestamp = formattedTimestamp ?? LogTimestampFormatter.format(entryTimestamp)
        self.source = source
        self.severity = severity
        self.subsystem = subsystem
        self.category = category
        self.message = message
        self.targetID = targetID
        self.serviceLabel = serviceLabel
        self.serviceColorIndex = serviceColorIndex
        self.annotation = annotation
        self.expandNestedJSON = expandNestedJSON
        self.origin = origin
        self.title = title
        self.tags = Self.normalizedTags(tags)
        self.isCollapsed = isCollapsed
        self.contextLines = contextLines
        self.workingDirectory = workingDirectory
        self.sourceSessionID = sourceSessionID
        self.sourceClearEpoch = sourceClearEpoch
        self.sourceSequence = sourceSequence
    }

    public init(
        id: UUID = UUID(),
        entry: LogEntry,
        capturedAt: Date = Date(),
        serviceLabel: String? = nil,
        serviceColorIndex: Int? = nil,
        annotation: String = "",
        expandNestedJSON: Bool = true,
        origin: LogNoteOriginKind = .logEntry,
        title: String? = nil,
        tags: [String] = [],
        isCollapsed: Bool = false,
        contextLines: [LogNoteContextLine] = [],
        workingDirectory: String? = nil,
        sourceSessionID: UUID? = nil,
        sourceClearEpoch: UInt64 = 0
    ) {
        self.init(
            id: id,
            capturedAt: capturedAt,
            entryTimestamp: entry.timestamp,
            formattedTimestamp: entry.formattedTimestamp,
            source: entry.source,
            severity: entry.severity,
            subsystem: entry.subsystem,
            category: entry.category,
            message: entry.message,
            targetID: entry.targetID,
            serviceLabel: serviceLabel ?? entry.serviceLabel,
            serviceColorIndex: serviceColorIndex ?? entry.serviceColorIndex,
            annotation: annotation,
            expandNestedJSON: expandNestedJSON,
            origin: origin,
            title: title,
            tags: tags,
            isCollapsed: isCollapsed,
            contextLines: contextLines,
            workingDirectory: workingDirectory,
            sourceSessionID: sourceSessionID,
            sourceClearEpoch: sourceClearEpoch,
            sourceSequence: entry.sequence
        )
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.capturedAt = try container.decode(Date.self, forKey: .capturedAt)
        self.entryTimestamp = try container.decode(Date.self, forKey: .entryTimestamp)
        self.formattedTimestamp = try container.decodeIfPresent(String.self, forKey: .formattedTimestamp)
            ?? LogTimestampFormatter.format(self.entryTimestamp)
        self.source = try container.decode(LogSourceKind.self, forKey: .source)
        self.severity = try container.decodeIfPresent(LogSeverity.self, forKey: .severity) ?? .default
        self.subsystem = try container.decodeIfPresent(String.self, forKey: .subsystem)
        self.category = try container.decodeIfPresent(String.self, forKey: .category)
        self.message = try container.decode(String.self, forKey: .message)
        self.targetID = try container.decodeIfPresent(String.self, forKey: .targetID)
        self.serviceLabel = try container.decodeIfPresent(String.self, forKey: .serviceLabel)
        self.serviceColorIndex = try container.decodeIfPresent(Int.self, forKey: .serviceColorIndex)
        self.annotation = try container.decodeIfPresent(String.self, forKey: .annotation) ?? ""
        self.expandNestedJSON = try container.decodeIfPresent(Bool.self, forKey: .expandNestedJSON) ?? true
        self.origin = try container.decodeIfPresent(LogNoteOriginKind.self, forKey: .origin) ?? .logEntry
        self.title = try container.decodeIfPresent(String.self, forKey: .title)
        self.tags = Self.normalizedTags(try container.decodeIfPresent([String].self, forKey: .tags) ?? [])
        self.isCollapsed = try container.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
        self.contextLines = try container.decodeIfPresent([LogNoteContextLine].self, forKey: .contextLines) ?? []
        self.workingDirectory = try container.decodeIfPresent(String.self, forKey: .workingDirectory)
        // Transient live-session pointers are intentionally omitted from persistence.
        self.sourceSessionID = nil
        self.sourceClearEpoch = 0
        self.sourceSequence = nil
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(capturedAt, forKey: .capturedAt)
        try container.encode(entryTimestamp, forKey: .entryTimestamp)
        try container.encode(formattedTimestamp, forKey: .formattedTimestamp)
        try container.encode(source, forKey: .source)
        try container.encode(severity, forKey: .severity)
        try container.encodeIfPresent(subsystem, forKey: .subsystem)
        try container.encodeIfPresent(category, forKey: .category)
        try container.encode(message, forKey: .message)
        try container.encodeIfPresent(targetID, forKey: .targetID)
        try container.encodeIfPresent(serviceLabel, forKey: .serviceLabel)
        try container.encodeIfPresent(serviceColorIndex, forKey: .serviceColorIndex)
        try container.encode(annotation, forKey: .annotation)
        try container.encode(expandNestedJSON, forKey: .expandNestedJSON)
        try container.encode(origin, forKey: .origin)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encode(tags, forKey: .tags)
        try container.encode(isCollapsed, forKey: .isCollapsed)
        try container.encode(contextLines, forKey: .contextLines)
        try container.encodeIfPresent(workingDirectory, forKey: .workingDirectory)
    }

    public static func normalizedTag(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func normalizedTags(_ rawTags: [String]) -> [String] {
        var result: [String] = []
        var seenLower = Set<String>()
        for raw in rawTags {
            guard let tag = normalizedTag(raw) else { continue }
            let key = tag.lowercased()
            if seenLower.insert(key).inserted {
                result.append(tag)
            }
        }
        return result
    }
}
