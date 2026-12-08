import Foundation

/// A single managed process definition inside a ``SavedProject``.
public struct SavedProjectProcess: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var command: String
    public var workingDirectory: String
    public var port: UInt16?

    public init(
        id: UUID = UUID(),
        name: String,
        command: String,
        workingDirectory: String,
        port: UInt16? = nil
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDir = workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        self.workingDirectory = trimmedDir.isEmpty ? "" : CanonicalPath.resolve(trimmedDir)
        self.port = port
    }
}

/// An in-app `mprocs`-style project grouping one or more process definitions across one or more folders.
public struct SavedProject: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var processes: [SavedProjectProcess]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        processes: [SavedProjectProcess] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.processes = processes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Persistent record of a previously discovered non-`systemNoise` listening port.
public struct PortHistoryItem: Codable, Equatable, Hashable, Identifiable, Sendable {
    public static let maxEntries = 200
    public static let ephemeralPortRange: ClosedRange<UInt16> = 49152...65535

    public static func isEphemeralPort(_ port: UInt16) -> Bool {
        ephemeralPortRange.contains(port)
    }

    public let id: String
    public var port: UInt16
    public var processName: String
    public var command: String?
    public var workingDirectory: String?
    public var isDocker: Bool
    public var firstSeenAt: Date
    public var lastSeenAt: Date

    public init(
        id: String? = nil,
        port: UInt16,
        processName: String,
        command: String? = nil,
        workingDirectory: String? = nil,
        isDocker: Bool = false,
        firstSeenAt: Date = Date(),
        lastSeenAt: Date = Date()
    ) {
        let normalizedDir = Self.normalizeWorkingDirectory(workingDirectory)
        let normalizedCmd = Self.normalizeCommand(command)
        self.id = id ?? Self.deduplicationKey(
            workingDirectory: normalizedDir,
            command: normalizedCmd,
            port: port
        )
        self.port = port
        self.processName = processName
        self.command = normalizedCmd
        self.workingDirectory = normalizedDir
        self.isDocker = isDocker
        self.firstSeenAt = firstSeenAt
        self.lastSeenAt = lastSeenAt
    }

    public static func normalizeWorkingDirectory(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return CanonicalPath.resolve(trimmed)
    }

    public static func normalizeCommand(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let normalized = raw
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return normalized.isEmpty ? nil : normalized
    }

    /// Canonical deduplication key built from normalized `(workingDirectory, command, port)`.
    public static func deduplicationKey(
        workingDirectory: String?,
        command: String?,
        port: UInt16
    ) -> String {
        let dir = normalizeWorkingDirectory(workingDirectory) ?? ""
        let cmd = normalizeCommand(command) ?? ""
        return "\(dir)::\(port)::\(cmd)"
    }
}

/// Filter criteria applied conjunctively in the menu bar popover.
public struct RuntimeFilterState: Codable, Equatable, Hashable, Sendable {
    public var showDockerItems: Bool
    public var showRunningOnly: Bool
    public var searchQuery: String

    public init(
        showDockerItems: Bool = false,
        showRunningOnly: Bool = false,
        searchQuery: String = ""
    ) {
        self.showDockerItems = showDockerItems
        self.showRunningOnly = showRunningOnly
        self.searchQuery = searchQuery
    }

    public var trimmedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public var isSearchActive: Bool {
        !trimmedSearchQuery.isEmpty
    }
}

/// Live runtime state resolved for a single ``SavedProjectProcess``.
public struct SavedProjectProcessRuntimeState: Equatable, Identifiable, Sendable {
    public var id: UUID { process.id }
    public let process: SavedProjectProcess
    public let livePort: ListeningPort?
    public let liveProcess: SystemProcess?
    public let supervisedProcess: SupervisedProcess?

    public init(
        process: SavedProjectProcess,
        livePort: ListeningPort? = nil,
        liveProcess: SystemProcess? = nil,
        supervisedProcess: SupervisedProcess? = nil
    ) {
        self.process = process
        self.livePort = livePort
        self.liveProcess = liveProcess
        self.supervisedProcess = supervisedProcess
    }

    public var isRunning: Bool {
        livePort != nil
            || liveProcess != nil
            || supervisedProcess?.state == .running
            || supervisedProcess?.state == .starting
    }

    public var isDocker: Bool {
        livePort.map(PortClassifier.isDockerPort) ?? false
    }
}

/// Popover projection for a ``SavedProject`` and its resolved process states.
public struct SavedProjectProjection: Equatable, Identifiable, Sendable {
    public var id: UUID { project.id }
    public let project: SavedProject
    public let processes: [SavedProjectProcessRuntimeState]

    public init(project: SavedProject, processes: [SavedProjectProcessRuntimeState]) {
        self.project = project
        self.processes = processes
    }

    public var groupID: RuntimeGroupID {
        .savedProject(id: project.id)
    }

    public var runningCount: Int {
        processes.filter(\.isRunning).count
    }

    public var totalCount: Int {
        processes.count
    }

    public var consoleSidebarItems: [ConsoleSidebarItem] {
        processes.map { .savedProcess(projectID: project.id, processID: $0.process.id) }
    }
}

/// Unified live-or-stopped row in the popover History section.
public struct HistoryRowProjection: Equatable, Identifiable, Sendable {
    public let id: String
    public let port: UInt16
    public let processName: String
    public let command: String?
    public let workingDirectory: String?
    public let isDocker: Bool
    public let isRunning: Bool
    public let lastSeenAt: Date
    public let livePort: ListeningPort?
    public let supervisedProcess: SupervisedProcess?
    public let historyItem: PortHistoryItem?

    public init(
        id: String,
        port: UInt16,
        processName: String,
        command: String? = nil,
        workingDirectory: String? = nil,
        isDocker: Bool,
        isRunning: Bool,
        lastSeenAt: Date,
        livePort: ListeningPort? = nil,
        supervisedProcess: SupervisedProcess? = nil,
        historyItem: PortHistoryItem? = nil
    ) {
        self.id = id
        self.port = port
        self.processName = processName
        self.command = command
        self.workingDirectory = workingDirectory
        self.isDocker = isDocker
        self.isRunning = isRunning
        self.lastSeenAt = lastSeenAt
        self.livePort = livePort
        self.supervisedProcess = supervisedProcess
        self.historyItem = historyItem
    }

    public var canRelaunch: Bool {
        !isRunning
            && !(command?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            && !(workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }
}

/// Unified filtered projection rendered by the menu bar popover.
public struct PopoverRuntimeProjection: Equatable, Sendable {
    public let savedProjects: [SavedProjectProjection]
    public let historyItems: [HistoryRowProjection]
    public let composeStacks: [ComposeStack]

    public init(
        savedProjects: [SavedProjectProjection],
        historyItems: [HistoryRowProjection],
        composeStacks: [ComposeStack]
    ) {
        self.savedProjects = savedProjects
        self.historyItems = historyItems
        self.composeStacks = composeStacks
    }

    public var isEmpty: Bool {
        savedProjects.isEmpty && historyItems.isEmpty && composeStacks.isEmpty
    }
}

/// Editable draft for a single process row inside the Saved Project editor sheet.
public struct SavedProjectProcessDraft: Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var command: String
    public var workingDirectory: String
    public var portText: String

    public init(
        id: UUID = UUID(),
        name: String = "",
        command: String = "",
        workingDirectory: String = "",
        portText: String = ""
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.workingDirectory = workingDirectory
        self.portText = portText
    }

    public init(from process: SavedProjectProcess) {
        self.id = process.id
        self.name = process.name
        self.command = process.command
        self.workingDirectory = process.workingDirectory
        self.portText = process.port.map(String.init) ?? ""
    }

    public func toSavedProjectProcess() -> SavedProjectProcess? {
        let trimmedCmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDir = workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCmd.isEmpty, !trimmedDir.isEmpty else { return nil }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = URL(fileURLWithPath: trimmedDir).lastPathComponent
        let resolvedName = trimmedName.isEmpty
            ? (fallbackName.isEmpty || fallbackName == "/" ? "process" : fallbackName)
            : trimmedName
        let trimmedPort = portText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedPort = UInt16(trimmedPort)
        return SavedProjectProcess(
            id: id,
            name: resolvedName,
            command: trimmedCmd,
            workingDirectory: trimmedDir,
            port: parsedPort
        )
    }
}

/// Editable draft for creating or updating a ``SavedProject`` in the popover sheet.
public struct SavedProjectEditorDraft: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let existingProjectID: UUID?
    public var name: String
    public var processes: [SavedProjectProcessDraft]
    public var validationError: String?

    public init(existingProject: SavedProject? = nil) {
        self.id = existingProject?.id ?? UUID()
        self.existingProjectID = existingProject?.id
        self.name = existingProject?.name ?? ""
        let mapped = existingProject?.processes.map(SavedProjectProcessDraft.init(from:)) ?? []
        self.processes = mapped.isEmpty ? [SavedProjectProcessDraft(name: "web")] : mapped
        self.validationError = nil
    }
}
