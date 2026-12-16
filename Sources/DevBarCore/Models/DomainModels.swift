import Foundation

public enum RuntimeTab: String, CaseIterable, Equatable, Hashable, Sendable {
    case dev
    case databases
    case aiAgents
    case docker
    case other

    public var displayName: String {
        switch self {
        case .dev: return "Dev"
        case .databases: return "DB"
        case .aiAgents: return "AI"
        case .docker: return "Docker"
        case .other: return "Other"
        }
    }

    public var systemImage: String {
        switch self {
        case .dev: return "terminal"
        case .databases: return "cylinder.split.1x2"
        case .aiAgents: return "sparkles"
        case .docker: return "shippingbox"
        case .other: return "macwindow"
        }
    }
}

public struct DevBarFeatureFlags: Equatable, Sendable {
    public var isProcessHistoryEnabled: Bool

    public static let `default` = DevBarFeatureFlags()

    public init(isProcessHistoryEnabled: Bool = true) {
        self.isProcessHistoryEnabled = isProcessHistoryEnabled
    }
}

public enum PortTier: String, Codable, CaseIterable, Comparable, Sendable {
    case workspaceOwned
    case unattachedDev
    case systemNoise

    public var sortRank: Int {
        switch self {
        case .workspaceOwned: return 0
        case .unattachedDev: return 1
        case .systemNoise: return 2
        }
    }

    public static func < (lhs: PortTier, rhs: PortTier) -> Bool {
        lhs.sortRank < rhs.sortRank
    }
}

public struct WorktreeEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public var path: String
    public var branch: String
    public var isDetachedHead: Bool
    public var isMainWorktree: Bool
    public var composeManifestPaths: [String]

    public init(
        path: String,
        branch: String,
        isDetachedHead: Bool = false,
        isMainWorktree: Bool = false,
        composeManifestPaths: [String] = []
    ) {
        let normalized = Self.normalizePath(path)
        self.id = normalized
        self.path = normalized
        self.branch = branch
        self.isDetachedHead = isDetachedHead
        self.isMainWorktree = isMainWorktree
        self.composeManifestPaths = composeManifestPaths.map(Self.normalizePath).sorted()
    }

    public static func normalizePath(_ rawPath: String) -> String {
        let expanded = (rawPath as NSString).expandingTildeInPath
        let standardized = URL(fileURLWithPath: expanded).standardizedFileURL.path
        if standardized.count > 1 && standardized.hasSuffix("/") {
            return String(standardized.dropLast())
        }
        return standardized
    }
}

public struct WorkspaceRepo: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var rootPath: String
    public var worktrees: [WorktreeEntry]
    public var isDynamicallyDiscovered: Bool

    public init(
        name: String? = nil,
        rootPath: String,
        worktrees: [WorktreeEntry] = [],
        isDynamicallyDiscovered: Bool = false
    ) {
        let normalized = WorktreeEntry.normalizePath(rootPath)
        self.id = normalized
        self.rootPath = normalized
        self.name = name ?? URL(fileURLWithPath: normalized).lastPathComponent
        self.worktrees = worktrees
        self.isDynamicallyDiscovered = isDynamicallyDiscovered
    }
}

public struct ListeningPort: Codable, Equatable, Hashable, Identifiable, Sendable {
    public enum SourceKind: String, Codable, Hashable, Sendable {
        case hostProcess
        case composeService
    }

    public let id: String
    public var port: UInt16
    public var pid: Int32
    public var ppid: Int32
    public var pgid: Int32
    public var uid: UInt32
    public var processName: String
    public var executablePath: String?
    public var workingDirectory: String?
    public var rootCommand: String?
    public var rootWorkingDirectory: String?
    public var rootPID: Int32?
    public var cpuPercent: Double
    public var memoryBytes: UInt64
    public var tier: PortTier
    public var source: SourceKind
    public var workspaceID: String?
    public var repoID: String?
    public var composeProjectName: String?
    public var composeServiceName: String?
    public var containerImageName: String?
    public var isRestartable: Bool

    public init(
        id: String? = nil,
        port: UInt16,
        pid: Int32,
        ppid: Int32 = 0,
        pgid: Int32 = 0,
        uid: UInt32 = 0,
        processName: String,
        executablePath: String? = nil,
        workingDirectory: String? = nil,
        rootCommand: String? = nil,
        rootWorkingDirectory: String? = nil,
        rootPID: Int32? = nil,
        cpuPercent: Double = 0,
        memoryBytes: UInt64 = 0,
        tier: PortTier,
        source: SourceKind = .hostProcess,
        workspaceID: String? = nil,
        repoID: String? = nil,
        composeProjectName: String? = nil,
        composeServiceName: String? = nil,
        containerImageName: String? = nil,
        isRestartable: Bool = true
    ) {
        self.id = id ?? "\(source.rawValue):\(port):\(pid):\(composeServiceName ?? "")"
        self.port = port
        self.pid = pid
        self.ppid = ppid
        self.pgid = pgid
        self.uid = uid
        self.processName = processName
        self.executablePath = executablePath
        self.workingDirectory = workingDirectory
        self.rootCommand = rootCommand
        self.rootWorkingDirectory = rootWorkingDirectory
        self.rootPID = rootPID
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.tier = tier
        self.source = source
        self.workspaceID = workspaceID
        self.repoID = repoID
        self.composeProjectName = composeProjectName
        self.composeServiceName = composeServiceName
        self.containerImageName = containerImageName
        self.isRestartable = isRestartable
    }

    public var displayPort: String {
        ":\(port)"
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
}

public struct ComposeServiceInstance: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { containerID }
    public var containerID: String
    public var serviceName: String
    public var imageName: String?
    public var state: String
    public var publishedPorts: [UInt16]

    public init(
        containerID: String,
        serviceName: String,
        imageName: String? = nil,
        state: String,
        publishedPorts: [UInt16] = []
    ) {
        self.containerID = containerID
        self.serviceName = serviceName
        self.imageName = imageName
        self.state = state
        self.publishedPorts = publishedPorts.sorted()
    }
}

public struct ComposeStack: Codable, Equatable, Hashable, Identifiable, Sendable {
    public enum Status: String, Codable, Equatable, Hashable, Sendable {
        case running
        case partial
        case stopped
        case transitioning
        case daemonOffline
    }

    public let id: String
    public var projectName: String
    public var workingDirectory: String
    public var manifestPath: String?
    public var workspaceID: String?
    public var repoID: String?
    public var status: Status
    public var services: [ComposeServiceInstance]

    public init(
        id: String? = nil,
        projectName: String,
        workingDirectory: String,
        manifestPath: String? = nil,
        workspaceID: String? = nil,
        repoID: String? = nil,
        status: Status,
        services: [ComposeServiceInstance] = []
    ) {
        let normalizedDir = WorktreeEntry.normalizePath(workingDirectory)
        self.id = id ?? "\(normalizedDir)#\(projectName)"
        self.projectName = projectName
        self.workingDirectory = normalizedDir
        self.manifestPath = manifestPath.map(WorktreeEntry.normalizePath)
        self.workspaceID = workspaceID
        self.repoID = repoID
        self.status = status
        self.services = services
    }
}

public struct LogRingBuffer: Codable, Equatable, Hashable, Sendable {
    public let capacity: Int
    private var pages = LogPages<String>()
    public var lines: [String] { Array(pages) }
    public var retainedIDs: Range<UInt64> {
        (totalAppendedCount - UInt64(count))..<totalAppendedCount
    }
    public subscript(lineID id: UInt64) -> String {
        pages[Int(id - retainedIDs.lowerBound)]
    }
    public var count: Int { pages.count }
    public private(set) var totalAppendedCount: UInt64

    public init(capacity: Int = 500, lines: [String] = [], totalAppendedCount: UInt64? = nil) {
        self.capacity = max(1, capacity)
        self.totalAppendedCount = totalAppendedCount ?? UInt64(lines.count)
        for line in lines.suffix(self.capacity) { pages.append(line) }
    }

    public mutating func append(_ line: String) {
        pages.append(line)
        totalAppendedCount &+= 1
        pages.trim(to: capacity)
    }

    public mutating func appendContents<S: Sequence>(of newLines: S) where S.Element == String {
        for line in newLines { append(line) }
    }

    public mutating func clear() { pages = LogPages() }

    private enum CodingKeys: CodingKey { case capacity, lines, totalAppendedCount }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(capacity: try container.decode(Int.self, forKey: .capacity),
                  lines: try container.decode([String].self, forKey: .lines),
                  totalAppendedCount: try container.decodeIfPresent(UInt64.self, forKey: .totalAppendedCount))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(capacity, forKey: .capacity)
        try container.encode(lines, forKey: .lines)
        try container.encode(totalAppendedCount, forKey: .totalAppendedCount)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(capacity)
        hasher.combine(totalAppendedCount)
        hasher.combine(count)
        for line in pages { hasher.combine(line) }
    }
}

public struct SupervisedProcess: Codable, Equatable, Hashable, Identifiable, Sendable {
    public enum State: String, Codable, Equatable, Hashable, Sendable {
        case starting
        case running
        case stopping
        case exited
        case failed
    }

    public static let defaultLogCapacity = 2_000

    public let id: String
    public var port: UInt16?
    public var workspacePath: String
    public var command: String
    public var pid: Int32?
    public var pgid: Int32?
    public var state: State
    public var exitCode: Int32?
    public var startedAt: Date
    public var logBuffer: LogRingBuffer

    public var logLines: [String] {
        logBuffer.lines
    }

    public init(
        id: String? = nil,
        port: UInt16? = nil,
        workspacePath: String,
        command: String,
        pid: Int32? = nil,
        pgid: Int32? = nil,
        state: State = .starting,
        exitCode: Int32? = nil,
        startedAt: Date = Date(),
        logBuffer: LogRingBuffer = LogRingBuffer(capacity: SupervisedProcess.defaultLogCapacity)
    ) {
        let normalizedPath = WorktreeEntry.normalizePath(workspacePath)
        self.id = id ?? "\(normalizedPath):\(port.map(String.init) ?? command)"
        self.port = port
        self.workspacePath = normalizedPath
        self.command = command
        self.pid = pid
        self.pgid = pgid
        self.state = state
        self.exitCode = exitCode
        self.startedAt = startedAt
        self.logBuffer = logBuffer
    }
}

public struct AppPreferences: Codable, Equatable, Sendable {
    public var watchedWorkspaceRoots: [String]
    public var preferredIDEBundleID: String?
    public var preferredTerminalBundleID: String?
    public var workspaceRestartCommands: [String: String]
    public var launchAtLogin: Bool
    public var showSystemNoisePorts: Bool
    public var groupExpansionOverrides: [String: Bool]
    public var savedProjects: [SavedProject]
    public var portHistory: [PortHistoryItem]
    public var showDockerItems: Bool
    public var showRunningOnly: Bool
    public var ignoredProcessRules: [IgnoredProcessRule]
    public var savedProcessAttachmentHints: [String: SavedProcessAttachmentHint]
    public var includeExportAttribution: Bool

    enum CodingKeys: String, CodingKey {
        case watchedWorkspaceRoots
        case preferredIDEBundleID
        case preferredTerminalBundleID
        case workspaceRestartCommands
        case launchAtLogin
        case showSystemNoisePorts
        case groupExpansionOverrides
        case savedProjects
        case portHistory
        case showDockerItems
        case showRunningOnly
        case ignoredProcessRules
        case savedProcessAttachmentHints
        case includeExportAttribution
    }

    public init(
        watchedWorkspaceRoots: [String] = [],
        preferredIDEBundleID: String? = nil,
        preferredTerminalBundleID: String? = nil,
        workspaceRestartCommands: [String: String] = [:],
        launchAtLogin: Bool = false,
        showSystemNoisePorts: Bool = false,
        groupExpansionOverrides: [String: Bool] = [:],
        savedProjects: [SavedProject] = [],
        portHistory: [PortHistoryItem] = [],
        showDockerItems: Bool = false,
        showRunningOnly: Bool = false,
        ignoredProcessRules: [IgnoredProcessRule] = [],
        savedProcessAttachmentHints: [String: SavedProcessAttachmentHint] = [:],
        includeExportAttribution: Bool = true
    ) {
        self.watchedWorkspaceRoots = Self.normalizeUniquePaths(watchedWorkspaceRoots)
        self.preferredIDEBundleID = preferredIDEBundleID
        self.preferredTerminalBundleID = preferredTerminalBundleID
        var normalizedOverrides: [String: String] = [:]
        for (rawKey, cmd) in workspaceRestartCommands {
            let trimmed = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                normalizedOverrides[WorktreeEntry.normalizePath(rawKey)] = trimmed
            }
        }
        self.workspaceRestartCommands = normalizedOverrides
        self.launchAtLogin = launchAtLogin
        self.showSystemNoisePorts = showSystemNoisePorts
        self.groupExpansionOverrides = groupExpansionOverrides
        self.savedProjects = savedProjects
        self.portHistory = portHistory
        self.showDockerItems = showDockerItems
        self.showRunningOnly = showRunningOnly
        var seenRuleIDs = Set<String>()
        self.ignoredProcessRules = ignoredProcessRules.filter { seenRuleIDs.insert($0.id).inserted }
        self.savedProcessAttachmentHints = savedProcessAttachmentHints
        self.includeExportAttribution = includeExportAttribution
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let watchedWorkspaceRoots = try container.decodeIfPresent([String].self, forKey: .watchedWorkspaceRoots) ?? []
        let preferredIDEBundleID = try container.decodeIfPresent(String.self, forKey: .preferredIDEBundleID)
        let preferredTerminalBundleID = try container.decodeIfPresent(String.self, forKey: .preferredTerminalBundleID)
        let workspaceRestartCommands = try container.decodeIfPresent([String: String].self, forKey: .workspaceRestartCommands) ?? [:]
        let launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        let showSystemNoisePorts = try container.decodeIfPresent(Bool.self, forKey: .showSystemNoisePorts) ?? false
        let groupExpansionOverrides = try container.decodeIfPresent([String: Bool].self, forKey: .groupExpansionOverrides) ?? [:]
        let savedProjects = try container.decodeIfPresent([SavedProject].self, forKey: .savedProjects) ?? []
        let portHistory = try container.decodeIfPresent([PortHistoryItem].self, forKey: .portHistory) ?? []
        let showDockerItems = try container.decodeIfPresent(Bool.self, forKey: .showDockerItems) ?? false
        let showRunningOnly = try container.decodeIfPresent(Bool.self, forKey: .showRunningOnly) ?? false
        let ignoredProcessRules = try container.decodeIfPresent([IgnoredProcessRule].self, forKey: .ignoredProcessRules) ?? []
        let savedProcessAttachmentHints = try container.decodeIfPresent([String: SavedProcessAttachmentHint].self, forKey: .savedProcessAttachmentHints) ?? [:]
        let includeExportAttribution = try container.decodeIfPresent(Bool.self, forKey: .includeExportAttribution) ?? true
        self.init(
            watchedWorkspaceRoots: watchedWorkspaceRoots,
            preferredIDEBundleID: preferredIDEBundleID,
            preferredTerminalBundleID: preferredTerminalBundleID,
            workspaceRestartCommands: workspaceRestartCommands,
            launchAtLogin: launchAtLogin,
            showSystemNoisePorts: showSystemNoisePorts,
            groupExpansionOverrides: groupExpansionOverrides,
            savedProjects: savedProjects,
            portHistory: portHistory,
            showDockerItems: showDockerItems,
            showRunningOnly: showRunningOnly,
            ignoredProcessRules: ignoredProcessRules,
            savedProcessAttachmentHints: savedProcessAttachmentHints,
            includeExportAttribution: includeExportAttribution
        )
    }

    public mutating func addWorkspaceRoot(_ path: String) {
        watchedWorkspaceRoots = Self.normalizeUniquePaths(watchedWorkspaceRoots + [path])
    }

    public mutating func removeWorkspaceRoot(_ path: String) {
        let target = WorktreeEntry.normalizePath(path)
        watchedWorkspaceRoots.removeAll { $0 == target }
    }

    public mutating func setRestartCommand(_ command: String?, forWorkspace path: String) {
        let key = WorktreeEntry.normalizePath(path)
        let trimmed = command?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            workspaceRestartCommands.removeValue(forKey: key)
        } else {
            workspaceRestartCommands[key] = trimmed
        }
    }

    public func restartCommand(forWorkspace path: String) -> String? {
        workspaceRestartCommands[WorktreeEntry.normalizePath(path)]
    }

    private static func normalizeUniquePaths(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in paths {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let normalized = WorktreeEntry.normalizePath(trimmed)
            if seen.insert(normalized).inserted {
                result.append(normalized)
            }
        }
        return result
    }
}
