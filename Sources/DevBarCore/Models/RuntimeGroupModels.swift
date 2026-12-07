import Foundation

public struct RuntimeGroupID: RawRepresentable, Hashable, Equatable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }

    public var inferredKind: RuntimeGroupKind {
        if rawValue.hasPrefix("project:") || rawValue.hasPrefix("saved:") {
            return .project
        }
        if rawValue.hasPrefix("compose:") {
            return .compose
        }
        return .app
    }

    public static func savedProject(id: UUID) -> RuntimeGroupID {
        RuntimeGroupID(rawValue: "saved:\(id.uuidString)")
    }

    public static func project(folderPath: String) -> RuntimeGroupID {
        RuntimeGroupID(rawValue: "project:\(CanonicalPath.resolve(folderPath))")
    }

    public static func app(bundlePath: String) -> RuntimeGroupID {
        RuntimeGroupID(rawValue: "app:\(CanonicalPath.resolve(bundlePath))")
    }

    public static func appName(_ processName: String) -> RuntimeGroupID {
        RuntimeGroupID(rawValue: "app:name:\(processName)")
    }

    public static func compose(projectName: String) -> RuntimeGroupID {
        RuntimeGroupID(rawValue: "compose:\(projectName)")
    }
}

public enum ConsoleGroupSelectionState: Equatable, Hashable, Sendable {
    case none
    case partial
    case all
}

public enum RuntimeGroupKind: String, Codable, Equatable, Hashable, Sendable {
    case project
    case app
    case compose
}

public struct RuntimeGroup: Equatable, Identifiable, Sendable {
    public let id: RuntimeGroupID
    public let kind: RuntimeGroupKind
    public var title: String
    public var subtitle: String?
    public var folder: FolderRuntimeGroup?
    public var ports: [ListeningPort]
    public var composeStacks: [ComposeStack]
    public var processes: [SystemProcess]
    public var containers: [ConsoleSidebarContainerItem]

    public init(
        id: RuntimeGroupID,
        kind: RuntimeGroupKind,
        title: String,
        subtitle: String? = nil,
        folder: FolderRuntimeGroup? = nil,
        ports: [ListeningPort] = [],
        composeStacks: [ComposeStack] = [],
        processes: [SystemProcess] = [],
        containers: [ConsoleSidebarContainerItem] = []
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.folder = folder
        self.ports = ports
        self.composeStacks = composeStacks
        self.processes = processes
        self.containers = containers
    }

    /// Number of items visible in the menu bar popover (ports + Compose stacks).
    public var menuBarItemCount: Int {
        ports.count + composeStacks.count
    }

    /// Number of items visible in the desktop console sidebar (processes + containers).
    public var consoleItemCount: Int {
        processes.count + containers.count
    }

    /// Ordered selectable Console sidebar items for this group (containers followed by host processes).
    public var consoleSidebarItems: [ConsoleSidebarItem] {
        containers.map(\.target.sidebarItem) + processes.map { .hostProcess(pid: $0.pid) }
    }

    /// Whether a Workspaces or Other group should flatten to a single top-level row in the Console sidebar.
    public var shouldFlattenInConsoleSidebar: Bool {
        consoleItemCount == 1
    }
}

public struct AppIdentity: Equatable, Hashable, Sendable {
    public let groupID: RuntimeGroupID
    public let displayName: String
    public let bundlePath: String?

    public init(groupID: RuntimeGroupID, displayName: String, bundlePath: String? = nil) {
        self.groupID = groupID
        self.displayName = displayName
        self.bundlePath = bundlePath
    }

    public static func resolve(executablePath: String?, processName: String) -> AppIdentity {
        if let executablePath {
            let trimmed = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let resolvedPath = CanonicalPath.resolve(trimmed)
                let components = URL(fileURLWithPath: resolvedPath).pathComponents
                if let appIndex = components.firstIndex(where: { $0.hasSuffix(".app") && $0.count > 4 }) {
                    let bundleComponents = Array(components[0...appIndex])
                    let bundlePath = NSString.path(withComponents: bundleComponents)
                    let appComponent = components[appIndex]
                    let displayName = String(appComponent.dropLast(4))
                    return AppIdentity(
                        groupID: .app(bundlePath: bundlePath),
                        displayName: displayName,
                        bundlePath: bundlePath
                    )
                }
            }
        }

        let trimmedName = processName.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = trimmedName.isEmpty ? "Unknown" : trimmedName
        return AppIdentity(
            groupID: .appName(fallbackName),
            displayName: fallbackName,
            bundlePath: nil
        )
    }
}
