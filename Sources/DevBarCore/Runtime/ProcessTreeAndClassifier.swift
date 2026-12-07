import Darwin
import Foundation

public struct ResolvedRootCommand: Equatable, Sendable {
    public var rootPID: Int32
    public var rootPGID: Int32
    public var command: String?
    public var workingDirectory: String?

    public init(
        rootPID: Int32,
        rootPGID: Int32,
        command: String?,
        workingDirectory: String?
    ) {
        self.rootPID = rootPID
        self.rootPGID = rootPGID
        self.command = command
        self.workingDirectory = workingDirectory
    }
}

public enum ProcessTreeResolver {
    private static let boundaryNames: Set<String> = [
        "launchd",
        "login",
        "sshd",
        "zsh", "-zsh",
        "bash", "-bash",
        "fish", "-fish",
        "sh", "-sh",
        "nu", "pwsh",
        "tmux", "tmux: server", "screen",
        "terminal",
        "iterm2", "itermserver",
        "ghostty",
        "warp",
        "alacritty",
        "kitty",
        "wezterm", "wezterm-gui",
        "cursor",
        "code",
        "zed",
        "xcode",
        "devbarapp"
    ]

    public static func resolveRoot(
        for leaf: RawProcessInfo,
        selfPID: Int32 = getpid(),
        lookup: (Int32) -> RawProcessInfo?
    ) -> ResolvedRootCommand {
        var current = leaf
        var visited: Set<Int32> = [leaf.pid]
        let maxHops = 16

        for _ in 0..<maxHops {
            let parentPID = current.ppid
            if parentPID <= 1 || parentPID == selfPID || visited.contains(parentPID) {
                break
            }
            guard let parent = lookup(parentPID) else {
                break
            }
            if isBoundaryProcess(parent, selfPID: selfPID) {
                break
            }
            visited.insert(parentPID)
            current = parent
        }

        let resolvedCmd = current.commandLine ?? leaf.commandLine
        let resolvedCwd = current.workingDirectory ?? leaf.workingDirectory
        let resolvedPGID = current.pgid > 0 ? current.pgid : leaf.pgid

        return ResolvedRootCommand(
            rootPID: current.pid,
            rootPGID: resolvedPGID,
            command: resolvedCmd,
            workingDirectory: resolvedCwd
        )
    }

    public static func isBoundaryProcess(_ proc: RawProcessInfo, selfPID: Int32 = getpid()) -> Bool {
        if proc.pid <= 1 || proc.pid == selfPID {
            return true
        }
        let lowerName = proc.name.lowercased()
        if boundaryNames.contains(lowerName) {
            return true
        }
        if let execPath = proc.executablePath?.lowercased() {
            let base = URL(fileURLWithPath: execPath).lastPathComponent
            if boundaryNames.contains(base) {
                return true
            }
            // GUI app main binaries inside .app/Contents/MacOS act as process-tree boundaries
            // (whereas Node/Python CLI tools run outside .app bundles or inside toolchains).
            if execPath.contains(".app/contents/macos/") && !execPath.contains("helper") {
                return true
            }
        }
        return false
    }
}

public enum PortClassifier {
    private static let explicitSystemNoiseNames: Set<String> = [
        "controlcenter",
        "airplayxpchelper",
        "rapportd",
        "sharingd",
        "mdnsresponder",
        "apsd",
        "identityservicesd",
        "cloudd",
        "bird",
        "homed",
        "mediaremoted",
        "universalaccessd",
        "windowserver",
        "figma",
        "figma_agent",
        "figmaagent",
        "spotify",
        "raycast",
        "slack",
        "discord",
        "1password",
        "1password-browser-support",
        "dropbox",
        "notion",
        "linear"
    ]

    private static let devRuntimePrefixesAndNames: Set<String> = [
        "node",
        "nodejs",
        "next-server",
        "bun",
        "deno",
        "python",
        "python3",
        "uvicorn",
        "gunicorn",
        "celery",
        "ruby",
        "puma",
        "rails",
        "bundle",
        "go",
        "air",
        "dlv",
        "cargo",
        "rustc",
        "java",
        "gradle",
        "kotlin",
        "dotnet",
        "php",
        "php-fpm",
        "beam.smp",
        "elixir",
        "erl",
        "postgres",
        "postmaster",
        "pg_ctl",
        "mysqld",
        "mariadbd",
        "redis-server",
        "valkey-server",
        "mongod",
        "clickhouse",
        "minio",
        "caddy",
        "nginx",
        "envoy",
        "traefik",
        "haproxy",
        "ngrok",
        "cloudflared",
        "kubectl",
        "vite",
        "esbuild",
        "turbopack",
        "webpack",
        "pnpm",
        "npm",
        "yarn"
    ]

    private static let containerProxyMarkers: [String] = [
        "com.docker.backend",
        "vpnkit-bridge",
        "docker-proxy",
        "orbstack",
        "limactl",
        "gvproxy",
        "rootlesskit"
    ]

    public static func isContainerRuntimeProxy(_ process: RawProcessInfo) -> Bool {
        matchesContainerProxy(
            name: process.name,
            executablePath: process.executablePath,
            commandLine: process.commandLine
        )
    }

    public static func isDockerPort(_ port: ListeningPort) -> Bool {
        if port.source == .composeService {
            return true
        }
        return matchesContainerProxy(
            name: port.processName,
            executablePath: port.executablePath,
            commandLine: port.rootCommand
        )
    }

    public static func isEphemeralOrTestHelperPort(_ port: ListeningPort) -> Bool {
        if PortHistoryItem.isEphemeralPort(port.port) {
            return true
        }
        let lowerCmd = port.rootCommand?.lowercased() ?? ""
        if lowerCmd.contains("xctest") || lowerCmd.contains("swiftpm-testing-helper") {
            return true
        }
        let lowerExec = port.executablePath?.lowercased() ?? ""
        if lowerExec.contains("/library/developer/") && lowerCmd.contains("python") && lowerCmd.contains(" -c ") {
            return true
        }
        return false
    }

    private static func matchesContainerProxy(
        name: String,
        executablePath: String?,
        commandLine: String?
    ) -> Bool {
        let lowerName = name.lowercased()
        let lowerPath = executablePath?.lowercased() ?? ""
        for marker in containerProxyMarkers {
            if lowerName.contains(marker) || lowerPath.contains(marker) {
                return true
            }
        }
        if lowerName == "ssh", let cmd = commandLine?.lowercased(),
           cmd.contains(".lima") || cmd.contains(".colima") {
            return true
        }
        return false
    }

    public static func classify(
        process: RawProcessInfo,
        workspaceMatch: WorkspaceMatch?
    ) -> PortTier {
        let lowerName = process.name.lowercased()
        let baseExecName = process.executablePath
            .map { URL(fileURLWithPath: $0).lastPathComponent.lowercased() } ?? lowerName

        if explicitSystemNoiseNames.contains(lowerName) || explicitSystemNoiseNames.contains(baseExecName) {
            return .systemNoise
        }

        if let execPath = process.executablePath?.lowercased() {
            if execPath.hasPrefix("/system/library/") || execPath.hasPrefix("/usr/libexec/") {
                if workspaceMatch == nil {
                    return .systemNoise
                }
            }
        }

        if workspaceMatch != nil {
            return .workspaceOwned
        }

        if isKnownDevBinary(name: lowerName) || isKnownDevBinary(name: baseExecName) {
            return .unattachedDev
        }

        return .systemNoise
    }

    public static func buildListeningPort(
        from sample: RawPortSample,
        root: ResolvedRootCommand,
        workspaceMatch: WorkspaceMatch?,
        preferences: AppPreferences,
        currentUID: UInt32 = getuid()
    ) -> ListeningPort {
        let tier = classify(process: sample.process, workspaceMatch: workspaceMatch)
        let workspacePath = workspaceMatch?.worktree.path
        let overrideCmd = workspacePath.flatMap { preferences.restartCommand(forWorkspace: $0) }
        let effectiveCommand = overrideCmd ?? root.command
        let effectiveCwd = workspacePath ?? root.workingDirectory ?? sample.process.workingDirectory

        let sameUserOrRoot = (currentUID == 0 || sample.process.uid == currentUID)
        let hasValidCommand = !(effectiveCommand?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasValidCwd = !(effectiveCwd?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let restartable = sameUserOrRoot && hasValidCommand && hasValidCwd && tier != .systemNoise

        return ListeningPort(
            port: sample.port,
            pid: sample.process.pid,
            ppid: sample.process.ppid,
            pgid: root.rootPGID > 0 ? root.rootPGID : sample.process.pgid,
            uid: sample.process.uid,
            processName: sample.process.name,
            executablePath: sample.process.executablePath,
            workingDirectory: sample.process.workingDirectory,
            rootCommand: effectiveCommand,
            rootWorkingDirectory: effectiveCwd,
            rootPID: root.rootPID,
            cpuPercent: sample.cpuPercent,
            memoryBytes: sample.process.memoryBytes,
            tier: tier,
            source: .hostProcess,
            workspaceID: workspaceMatch?.worktree.id,
            repoID: workspaceMatch?.repo.id,
            isRestartable: restartable
        )
    }

    private static func isKnownDevBinary(name: String) -> Bool {
        if devRuntimePrefixesAndNames.contains(name) {
            return true
        }
        // Match versioned runtime binaries such as python3.12, postgres16, php8.3, node22
        for prefix in ["python3.", "python2.", "node", "ruby", "php", "postgres", "redis", "beam", "java"] {
            if name.hasPrefix(prefix) {
                let suffix = name.dropFirst(prefix.count)
                if suffix.allSatisfy({ $0.isNumber || $0 == "." || $0 == "-" }) {
                    return true
                }
            }
        }
        return false
    }
}
