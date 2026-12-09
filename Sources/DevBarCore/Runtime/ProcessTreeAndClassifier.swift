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
    private static let hardBoundaryNames: Set<String> = [
        "launchd",
        "login",
        "sshd",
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
        "devbarapp",
        "mprocs",
        "overmind",
        "foreman",
        "hivemind",
        "honcho",
        "zellij",
        "byobu",
        "supervisord",
        "pm2"
    ]

    private static let shellNames: Set<String> = [
        "zsh", "-zsh",
        "bash", "-bash",
        "fish", "-fish",
        "sh", "-sh",
        "dash", "-dash",
        "ksh", "-ksh",
        "nu", "pwsh"
    ]

    private static let packageManagerNames: Set<String> = [
        "npm",
        "npx",
        "yarn",
        "pnpm",
        "bun"
    ]

    private static let nodeScriptManagerMap: [String: String] = [
        "npm": "npm",
        "npm-cli.js": "npm",
        "npx": "npx",
        "npx-cli.js": "npx",
        "yarn": "yarn",
        "yarn.js": "yarn",
        "yarn.cjs": "yarn",
        "pnpm": "pnpm",
        "pnpm.cjs": "pnpm",
        "pnpm.mjs": "pnpm"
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
            if isHardBoundaryProcess(parent, selfPID: selfPID) {
                break
            }
            if isShellProcess(parent) {
                guard isWalkableIntermediateSubshell(
                    parent,
                    selfPID: selfPID,
                    visited: visited,
                    lookup: lookup
                ) else {
                    break
                }
            }
            visited.insert(parentPID)
            current = parent
        }

        let rawCmd = current.commandLine ?? leaf.commandLine
        var resolvedCmd = rawCmd.map(normalizeRunnerCommand)
        var resolvedCwd = current.workingDirectory ?? leaf.workingDirectory
        let resolvedPGID = current.pgid > 0 ? current.pgid : leaf.pgid

        if !isPackageManagerCommand(resolvedCmd),
           let runnerEnv = firstValidRunnerEnvironment(current.runnerEnvironment, leaf.runnerEnvironment),
           let event = runnerEnv.lifecycleEvent?.trimmingCharacters(in: .whitespacesAndNewlines),
           !event.isEmpty {
            let manager = detectPackageManager(from: runnerEnv)
            resolvedCmd = "\(manager) run \(event)"
            if let pkgPath = runnerEnv.packageJSONPath?.trimmingCharacters(in: .whitespacesAndNewlines),
               !pkgPath.isEmpty {
                let pkgDir = URL(fileURLWithPath: pkgPath).deletingLastPathComponent().path
                if pkgDir.count > 1 && pkgDir.hasSuffix("/") {
                    resolvedCwd = String(pkgDir.dropLast())
                } else if !pkgDir.isEmpty {
                    resolvedCwd = pkgDir
                }
            }
        }

        return ResolvedRootCommand(
            rootPID: current.pid,
            rootPGID: resolvedPGID,
            command: resolvedCmd,
            workingDirectory: resolvedCwd
        )
    }

    public static func isBoundaryProcess(_ proc: RawProcessInfo, selfPID: Int32 = getpid()) -> Bool {
        isHardBoundaryProcess(proc, selfPID: selfPID) || isShellProcess(proc)
    }

    /// Rewrites leading node-wrapped package-manager CLI invocations (e.g. `node .../npm-cli.js run dev`)
    /// to their canonical CLI form (`npm run dev`), leaving plain `node` commands unchanged.
    public static func normalizeRunnerCommand(_ command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return command
        }

        guard let first = nextToken(in: trimmed, from: trimmed.startIndex),
              isNodeExecutable(first.value),
              let second = nextToken(in: trimmed, from: first.endIndex) else {
            return command
        }

        let scriptBase = URL(fileURLWithPath: second.value).lastPathComponent.lowercased()
        guard let canonicalCLI = nodeScriptManagerMap[scriptBase] else {
            return command
        }

        let remainder = trimmed[second.endIndex...].drop(while: { $0 == " " || $0 == "\t" })
        if remainder.isEmpty {
            return canonicalCLI
        }
        return "\(canonicalCLI) \(remainder)"
    }

    private static func isHardBoundaryProcess(_ proc: RawProcessInfo, selfPID: Int32) -> Bool {
        if proc.pid <= 1 || proc.pid == selfPID {
            return true
        }
        let lowerName = proc.name.lowercased()
        if hardBoundaryNames.contains(lowerName) {
            return true
        }
        if let execPath = proc.executablePath?.lowercased() {
            let base = URL(fileURLWithPath: execPath).lastPathComponent
            if hardBoundaryNames.contains(base) {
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

    private static func isShellProcess(_ proc: RawProcessInfo) -> Bool {
        let lowerName = proc.name.lowercased()
        if shellNames.contains(lowerName) {
            return true
        }
        if let execPath = proc.executablePath?.lowercased() {
            let base = URL(fileURLWithPath: execPath).lastPathComponent
            if shellNames.contains(base) {
                return true
            }
        }
        return false
    }

    private static func isWalkableIntermediateSubshell(
        _ proc: RawProcessInfo,
        selfPID: Int32,
        visited: Set<Int32>,
        lookup: (Int32) -> RawProcessInfo?
    ) -> Bool {
        guard hasInlineScriptFlag(commandLine: proc.commandLine) else {
            return false
        }
        let parentPID = proc.ppid
        guard parentPID > 1 && parentPID != selfPID && !visited.contains(parentPID) else {
            return false
        }
        guard let parent = lookup(parentPID) else {
            return false
        }
        if isHardBoundaryProcess(parent, selfPID: selfPID) {
            return false
        }
        if isShellProcess(parent) {
            return isWalkableIntermediateSubshell(
                parent,
                selfPID: selfPID,
                visited: visited.union([proc.pid]),
                lookup: lookup
            )
        }
        return true
    }

    private static func hasInlineScriptFlag(commandLine: String?) -> Bool {
        guard let commandLine else {
            return false
        }
        let trimmed = commandLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let first = nextToken(in: trimmed, from: trimmed.startIndex) else {
            return false
        }
        var cursor = first.endIndex
        while let token = nextToken(in: trimmed, from: cursor) {
            cursor = token.endIndex
            if token.value == "--" {
                break
            }
            if token.value.hasPrefix("-") {
                if !token.value.hasPrefix("--") && token.value.dropFirst().contains("c") {
                    return true
                }
            } else {
                // Stop scanning once a non-option positional argument (e.g., script path) is reached.
                break
            }
        }
        return false
    }

    private static func isNodeExecutable(_ token: String) -> Bool {
        let base = URL(fileURLWithPath: token).lastPathComponent.lowercased()
        if base == "node" || base == "nodejs" {
            return true
        }
        if base.hasPrefix("node") {
            let suffix = base.dropFirst(4)
            return !suffix.isEmpty && suffix.allSatisfy { $0.isNumber || $0 == "." || $0 == "-" }
        }
        return false
    }

    private static func isPackageManagerCommand(_ command: String?) -> Bool {
        guard let command else {
            return false
        }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let first = nextToken(in: trimmed, from: trimmed.startIndex) else {
            return false
        }
        let base = URL(fileURLWithPath: first.value).lastPathComponent.lowercased()
        return packageManagerNames.contains(base)
    }

    private static func firstValidRunnerEnvironment(
        _ primary: RunnerEnvironment?,
        _ secondary: RunnerEnvironment?
    ) -> RunnerEnvironment? {
        for candidate in [primary, secondary] {
            if let env = candidate,
               let event = env.lifecycleEvent?.trimmingCharacters(in: .whitespacesAndNewlines),
               !event.isEmpty,
               event.lowercased() != "npx" {
                return env
            }
        }
        return nil
    }

    private static func detectPackageManager(from env: RunnerEnvironment) -> String {
        if let ua = env.userAgent?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !ua.isEmpty {
            for manager in ["pnpm", "yarn", "bun", "npm"] {
                if ua == manager || ua.hasPrefix("\(manager)/") {
                    return manager
                }
            }
        }
        if let execPath = env.execPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !execPath.isEmpty {
            let base = URL(fileURLWithPath: execPath).lastPathComponent.lowercased()
            // Check "pnpm" before "npm" because "pnpm" contains "npm".
            for manager in ["pnpm", "yarn", "bun", "npm"] {
                if base.contains(manager) {
                    return manager
                }
            }
        }
        return "npm"
    }

    private static func nextToken(
        in text: String,
        from start: String.Index
    ) -> (value: String, endIndex: String.Index)? {
        var idx = start
        while idx < text.endIndex && (text[idx] == " " || text[idx] == "\t") {
            idx = text.index(after: idx)
        }
        guard idx < text.endIndex else {
            return nil
        }

        var result = ""
        let firstChar = text[idx]
        if firstChar == "\"" || firstChar == "'" {
            let quote = firstChar
            idx = text.index(after: idx)
            while idx < text.endIndex {
                let ch = text[idx]
                if quote == "\"" && ch == "\\" {
                    let next = text.index(after: idx)
                    if next < text.endIndex {
                        result.append(text[next])
                        idx = text.index(after: next)
                        continue
                    }
                }
                if ch == quote {
                    idx = text.index(after: idx)
                    break
                }
                result.append(ch)
                idx = text.index(after: idx)
            }
        } else {
            while idx < text.endIndex {
                let ch = text[idx]
                if ch == " " || ch == "\t" {
                    break
                }
                if ch == "\\" {
                    let next = text.index(after: idx)
                    if next < text.endIndex {
                        result.append(text[next])
                        idx = text.index(after: next)
                        continue
                    }
                }
                result.append(ch)
                idx = text.index(after: idx)
            }
        }
        return (result, idx)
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

    public static func tab(for port: ListeningPort) -> RuntimeTab {
        if isDockerPort(port) {
            return .docker
        }
        if port.tier == .systemNoise {
            return .other
        }
        return .dev
    }

    public static func tab(
        for process: SystemProcess,
        hostPortsByPID: [Int32: [ListeningPort]] = [:],
        workspaceMatch: WorkspaceMatch? = nil
    ) -> RuntimeTab {
        let pidPorts = hostPortsByPID[process.pid] ?? []
        if pidPorts.contains(where: { tab(for: $0) == .docker }) ||
            matchesContainerProxy(
                name: process.name,
                executablePath: process.executablePath,
                commandLine: process.commandLine
            ) {
            return .docker
        }
        if process.isSupervised || pidPorts.contains(where: { tab(for: $0) == .dev }) {
            return .dev
        }
        let raw = RawProcessInfo(
            pid: process.pid,
            ppid: process.ppid,
            pgid: process.pgid,
            uid: process.uid,
            name: process.name,
            executablePath: process.executablePath,
            workingDirectory: process.workingDirectory,
            commandLine: process.commandLine,
            memoryBytes: process.memoryBytes
        )
        switch classify(process: raw, workspaceMatch: workspaceMatch) {
        case .workspaceOwned, .unattachedDev:
            return .dev
        case .systemNoise:
            return .other
        }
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
