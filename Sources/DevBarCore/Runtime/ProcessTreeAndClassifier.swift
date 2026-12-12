import Darwin
import Foundation

public struct ResolvedRootCommand: Equatable, Sendable {
    public var rootPID: Int32
    public var rootPGID: Int32
    public var command: String?
    public var workingDirectory: String?
    public var rootProcessName: String?

    public init(
        rootPID: Int32,
        rootPGID: Int32,
        command: String?,
        workingDirectory: String?,
        rootProcessName: String? = nil
    ) {
        self.rootPID = rootPID
        self.rootPGID = rootPGID
        self.command = command
        self.workingDirectory = workingDirectory
        self.rootProcessName = rootProcessName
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
        isExecutableFile: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        lookup: (Int32) -> RawProcessInfo?
    ) -> ResolvedRootCommand {
        var current = leaf
        var visited: Set<Int32> = [leaf.pid]
        var walkedNodes: [RawProcessInfo] = [leaf]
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
            walkedNodes.append(parent)
        }

        let rawCmd = current.commandLine ?? leaf.commandLine
        var resolvedCmd = rawCmd.map(normalizeRunnerCommand)
        let wasNormalized = (resolvedCmd != rawCmd)
        var resolvedCwd = current.workingDirectory ?? leaf.workingDirectory
        let resolvedPGID = current.pgid > 0 ? current.pgid : leaf.pgid
        var usedRunnerEnvFallback = false

        let orderedNodes = Array(walkedNodes.reversed())
        let orderedEnvs = orderedNodes.map(\.runnerEnvironment)
        if !isCompletePackageManagerCommand(resolvedCmd),
           let runnerEnv = firstValidRunnerEnvironment(orderedEnvs),
           let event = runnerEnv.lifecycleEvent?.trimmingCharacters(in: .whitespacesAndNewlines),
           !event.isEmpty {
            let manager = detectPackageManager(from: runnerEnv)
            resolvedCmd = "\(manager) run \(event)"
            usedRunnerEnvFallback = true
            if let pkgDir = packageDirectory(from: runnerEnv.packageJSONPath) {
                resolvedCwd = pkgDir
            }
        } else if isPackageManagerCommand(resolvedCmd),
                  !hasExplicitWorkspaceOrPrefixSelector(resolvedCmd),
                  let scriptName = extractPackageManagerScriptName(from: resolvedCmd) {
            // If npm was invoked in or targeting a subfolder (e.g. `Work/mentor-dmg/admin/package.json`
            // or `npm --prefix admin run start` where `process.title` stripped `--prefix admin`),
            // align workingDirectory with the matching lifecycle event's package.json directory.
            for env in orderedEnvs.compactMap({ $0 }) {
                let event = env.lifecycleEvent?.trimmingCharacters(in: .whitespacesAndNewlines)
                if event == scriptName, let pkgDir = packageDirectory(from: env.packageJSONPath) {
                    resolvedCwd = pkgDir
                    break
                }
            }
        }

        if let cmd = resolvedCmd {
            resolvedCmd = qualifyVersionedPackageManagerCommand(
                cmd,
                rawCommand: rawCmd,
                candidateExecutablePaths: orderedNodes.map(\.executablePath),
                runnerEnvironments: orderedEnvs,
                isExecutableFile: isExecutableFile
            )
        }

        let resolvedProcessName: String
        if current.pid != leaf.pid || usedRunnerEnvFallback || wasNormalized {
            resolvedProcessName = resolveDisplayName(forRootProcess: current, resolvedCommand: resolvedCmd)
        } else {
            resolvedProcessName = current.name
        }

        return ResolvedRootCommand(
            rootPID: current.pid,
            rootPGID: resolvedPGID,
            command: resolvedCmd,
            workingDirectory: resolvedCwd,
            rootProcessName: resolvedProcessName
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

        // Unwrap a single quoted proctitle string such as `"npm run dev"` if present.
        let unquoted: String
        if trimmed.count >= 2,
           ((trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"")) || (trimmed.hasPrefix("'") && trimmed.hasSuffix("'"))),
           let inner = unwrapSingleQuotedPackageManagerTitle(trimmed) {
            unquoted = inner
        } else {
            unquoted = trimmed
        }

        guard let first = nextToken(in: unquoted, from: unquoted.startIndex),
              isNodeExecutable(first.value),
              let second = nextToken(in: unquoted, from: first.endIndex) else {
            return unquoted == trimmed ? command : unquoted
        }

        let scriptBase = URL(fileURLWithPath: second.value).lastPathComponent.lowercased()
        guard let canonicalCLI = nodeScriptManagerMap[scriptBase] else {
            return unquoted == trimmed ? command : unquoted
        }

        let remainder = unquoted[second.endIndex...].drop(while: { $0 == " " || $0 == "\t" })
        if remainder.isEmpty {
            return canonicalCLI
        }
        return "\(canonicalCLI) \(remainder)"
    }

    /// Derives a concise display name from a shell/runner command string (e.g. `"npm run dev"`,
    /// `"PORT=3000 npm run dev"` -> `"npm run dev"`, `"pnpm --filter web dev"` -> `"pnpm --filter web dev"`).
    public static func displayName(forCommand command: String) -> String? {
        let normalized = normalizeRunnerCommand(command).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }

        let tokens = tokenize(normalized)
        guard !tokens.isEmpty else { return nil }

        // Skip leading KEY=VALUE environment assignments (e.g. PORT=3000 npm run dev).
        var startIndex = 0
        while startIndex < tokens.count && isEnvAssignmentToken(tokens[startIndex]) {
            startIndex += 1
        }
        guard startIndex < tokens.count else { return nil }

        let effectiveTokens = Array(tokens[startIndex...])
        if let runnerName = conciseRunnerDisplayName(fromTokens: effectiveTokens) {
            return runnerName
        }

        let firstBase = URL(fileURLWithPath: effectiveTokens[0]).lastPathComponent
        if isNodeExecutable(effectiveTokens[0]),
           effectiveTokens.count >= 2,
           let binTool = nodeModulesBinName(from: effectiveTokens[1]) {
            return binTool
        }
        return firstBase.isEmpty ? nil : firstBase
    }

    /// Returns true if two command strings represent the same executable and arguments, ignoring
    /// leading `KEY=VALUE` environment assignments and executable directory prefixes (e.g.
    /// `"/Users/user/.nvm/versions/node/v16.20.2/bin/npm run start"` matches `"npm run start"`).
    public static func commandsAreEquivalent(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let normL = PortHistoryItem.normalizeCommand(lhs),
              let normR = PortHistoryItem.normalizeCommand(rhs) else {
            return false
        }
        if normL == normR {
            return true
        }
        guard let canonL = canonicalComparableCommand(normL),
              let canonR = canonicalComparableCommand(normR) else {
            return false
        }
        return canonL == canonR
    }

    /// If the command's leading executable token is an absolute path outside standard system root
    /// directories (`/usr/bin`, `/bin`, `/usr/sbin`, `/sbin`), returns its parent `bin` directory
    /// so shells can prepend it to `PATH` (critical for version-managed shims like `.nvm/.../bin/npm`
    /// whose `#!/usr/bin/env node` shebang requires matching `node` first on `PATH`).
    public static func leadingToolchainBinDirectory(in command: String) -> String? {
        let tokens = tokenize(command.trimmingCharacters(in: .whitespacesAndNewlines))
        var idx = 0
        while idx < tokens.count && isEnvAssignmentToken(tokens[idx]) {
            idx += 1
        }
        guard idx < tokens.count else { return nil }
        let exe = tokens[idx]
        guard exe.hasPrefix("/") else { return nil }
        let binDir = URL(fileURLWithPath: exe).deletingLastPathComponent().path
        let systemBins: Set<String> = ["/usr/bin", "/bin", "/usr/sbin", "/sbin", "/"]
        guard !binDir.isEmpty, !systemBins.contains(binDir) else { return nil }
        return binDir
    }

    private static func canonicalComparableCommand(_ raw: String) -> String? {
        let normalized = normalizeRunnerCommand(raw)
        let tokens = tokenize(normalized)
        var idx = 0
        while idx < tokens.count && isEnvAssignmentToken(tokens[idx]) {
            idx += 1
        }
        guard idx < tokens.count else { return nil }
        var effective = Array(tokens[idx...])
        let baseExe = URL(fileURLWithPath: effective[0]).lastPathComponent.lowercased()
        guard !baseExe.isEmpty else { return nil }
        effective[0] = baseExe
        return effective.joined(separator: " ")
    }

    private static func packageDirectory(from packageJSONPath: String?) -> String? {
        guard let pkgPath = packageJSONPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !pkgPath.isEmpty else {
            return nil
        }
        let pkgDir = URL(fileURLWithPath: pkgPath).deletingLastPathComponent().path
        if pkgDir.count > 1 && pkgDir.hasSuffix("/") {
            return String(pkgDir.dropLast())
        }
        return pkgDir.isEmpty ? nil : pkgDir
    }

    private static func hasExplicitWorkspaceOrPrefixSelector(_ command: String?) -> Bool {
        guard let command else { return false }
        let tokens = tokenize(command)
        guard tokens.count > 1 else { return false }
        let selectorFlags: Set<String> = [
            "--filter", "-F",
            "--workspace", "--workspaces", "-w", "-ws",
            "--prefix", "-C", "--cwd"
        ]
        for idx in 1..<tokens.count {
            let tok = tokens[idx]
            if tok == "--" {
                break
            }
            if selectorFlags.contains(tok) {
                return true
            }
            if tok.hasPrefix("--filter=") || tok.hasPrefix("--workspace=")
                || tok.hasPrefix("--prefix=") || tok.hasPrefix("--cwd=") {
                return true
            }
            if idx == 1 && tok == "workspace" {
                return true
            }
        }
        return false
    }

    private static func extractPackageManagerScriptName(from command: String?) -> String? {
        guard let command else { return nil }
        let tokens = tokenize(command)
        guard tokens.count >= 2 else { return nil }
        let manager = URL(fileURLWithPath: tokens[0]).lastPathComponent.lowercased()
        guard packageManagerNames.contains(manager), manager != "npx" else { return nil }
        var idx = 1
        while idx < tokens.count {
            let tok = tokens[idx]
            if tok == "--" { break }
            if tok.hasPrefix("-") {
                idx += 1
                continue
            }
            if tok == "run" || tok == "run-script" {
                idx += 1
                continue
            }
            return tok
        }
        return nil
    }

    private static func qualifyVersionedPackageManagerCommand(
        _ command: String,
        rawCommand: String?,
        candidateExecutablePaths: [String?],
        runnerEnvironments: [RunnerEnvironment?],
        isExecutableFile: (String) -> Bool
    ) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = nextToken(in: trimmed, from: trimmed.startIndex),
              !first.value.contains("/") else {
            return command
        }
        let manager = first.value.lowercased()
        guard packageManagerNames.contains(manager) else {
            return command
        }

        let rawFirstToken = rawCommand.flatMap { raw -> String? in
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return nextToken(in: t, from: t.startIndex)?.value
        }
        let envExecPaths = runnerEnvironments.compactMap { $0?.execPath?.trimmingCharacters(in: .whitespacesAndNewlines) }

        var probePaths: [String] = []
        if let rawFirstToken, rawFirstToken.hasPrefix("/") {
            probePaths.append(rawFirstToken)
        }
        for path in candidateExecutablePaths {
            if let p = path?.trimmingCharacters(in: .whitespacesAndNewlines), p.hasPrefix("/") {
                probePaths.append(p)
            }
        }
        for path in envExecPaths where path.hasPrefix("/") {
            probePaths.append(path)
        }

        for probePath in probePaths {
            guard let toolchainRoot = extractVersionedNodeToolchainRoot(from: probePath) else {
                continue
            }
            let qualifiedCLI = "\(toolchainRoot)/bin/\(manager)"
            let hasEnvInToolchain = envExecPaths.contains { $0.hasPrefix(toolchainRoot + "/") }
            let hasRawInToolchain = (rawCommand?.contains(toolchainRoot + "/") == true)
            guard isExecutableFile(qualifiedCLI) || hasEnvInToolchain || hasRawInToolchain else {
                continue
            }

            let formattedCLI = (qualifiedCLI.contains(" ") || qualifiedCLI.contains("\t"))
                ? "\"\(qualifiedCLI)\""
                : qualifiedCLI
            let remainder = trimmed[first.endIndex...].drop(while: { $0 == " " || $0 == "\t" })
            return remainder.isEmpty ? formattedCLI : "\(formattedCLI) \(remainder)"
        }

        return command
    }

    private static func extractVersionedNodeToolchainRoot(from path: String) -> String? {
        let components = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard components.count >= 3 else { return nil }

        for i in 0..<components.count {
            // nvm & n: .../<nvm-or-n>/versions/node/<version>/...
            if i + 2 < components.count,
               components[i] == "versions",
               components[i + 1] == "node" {
                return "/" + components[0...(i + 2)].joined(separator: "/")
            }
            // fnm multishells: .../fnm_multishells/<id>/...
            if i + 1 < components.count,
               components[i] == "fnm_multishells" {
                return "/" + components[0...(i + 1)].joined(separator: "/")
            }
            // fnm node-versions: .../node-versions/<version>/installation/...
            if i + 2 < components.count,
               components[i] == "node-versions",
               components[i + 2] == "installation" {
                return "/" + components[0...(i + 2)].joined(separator: "/")
            }
            // asdf / mise / rtx: .../installs/(node|nodejs)/<version>/...
            if i + 2 < components.count,
               components[i] == "installs",
               (components[i + 1] == "node" || components[i + 1] == "nodejs") {
                return "/" + components[0...(i + 2)].joined(separator: "/")
            }
            // volta: .../.volta/tools/image/node/<version>/...
            if i + 3 < components.count,
               components[i] == "tools",
               components[i + 1] == "image",
               components[i + 2] == "node" {
                return "/" + components[0...(i + 3)].joined(separator: "/")
            }
            // nodenv: .../.nodenv/versions/<version>/...
            if i + 2 < components.count,
               components[i] == ".nodenv",
               components[i + 1] == "versions" {
                return "/" + components[0...(i + 2)].joined(separator: "/")
            }
        }
        return nil
    }

    private static func unwrapSingleQuotedPackageManagerTitle(_ trimmed: String) -> String? {
        let quote = trimmed.first!
        let inner = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !inner.isEmpty, !inner.contains(quote) else { return nil }
        guard let first = nextToken(in: inner, from: inner.startIndex) else { return nil }
        let base = URL(fileURLWithPath: first.value).lastPathComponent.lowercased()
        guard packageManagerNames.contains(base) else { return nil }
        return inner
    }

    private static func resolveDisplayName(
        forRootProcess root: RawProcessInfo,
        resolvedCommand: String?
    ) -> String {
        if let cmd = resolvedCommand {
            let tokens = tokenize(cmd)
            if let runnerName = conciseRunnerDisplayName(fromTokens: tokens) {
                return runnerName
            }
            if isNodeExecutable(root.name),
               tokens.count >= 2,
               isNodeExecutable(tokens[0]),
               let binTool = nodeModulesBinName(from: tokens[1]) {
                return binTool
            }
        }
        let trimmed = root.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "unknown" : trimmed
    }

    private static func conciseRunnerDisplayName(fromTokens tokens: [String]) -> String? {
        guard let first = tokens.first else { return nil }
        let manager = URL(fileURLWithPath: first).lastPathComponent.lowercased()
        guard packageManagerNames.contains(manager) else { return nil }
        guard tokens.count > 1 else { return manager }

        var parts: [String] = [manager]
        var idx = 1
        var sawScriptName = false

        while idx < tokens.count {
            let tok = tokens[idx]
            if tok == "--" {
                break
            }
            if tok.hasPrefix("-") {
                if sawScriptName {
                    // Stop at trailing flags after script name (e.g. npm run dev --port=3000)
                    break
                }
                // Preserve workspace/filter selector flags before script name (e.g. pnpm --filter web dev)
                if tok == "--filter" || tok == "-F" || tok == "--workspace" || tok == "-w" || tok == "--cwd" {
                    parts.append(tok)
                    if idx + 1 < tokens.count {
                        parts.append(tokens[idx + 1])
                        idx += 2
                        continue
                    }
                }
                idx += 1
                continue
            }

            if tok == "workspace" && idx + 1 < tokens.count {
                parts.append(tok)
                parts.append(tokens[idx + 1])
                idx += 2
                continue
            }

            parts.append(tok)
            if tok == "run" || tok == "run-script" || tok == "exec" {
                idx += 1
                continue
            }
            sawScriptName = true
            if manager == "npx" {
                break
            }
            idx += 1
            if sawScriptName {
                break
            }
        }

        return parts.joined(separator: " ")
    }

    private static func isEnvAssignmentToken(_ token: String) -> Bool {
        guard let eqIndex = token.firstIndex(of: "="), eqIndex > token.startIndex else {
            return false
        }
        let key = token[..<eqIndex]
        return key.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    private static func nodeModulesBinName(from path: String) -> String? {
        let lower = path.lowercased()
        guard lower.contains("/node_modules/.bin/") || lower.hasPrefix("node_modules/.bin/") else {
            return nil
        }
        let base = URL(fileURLWithPath: path).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? nil : base
    }

    private static func tokenize(_ text: String) -> [String] {
        var result: [String] = []
        var cursor = text.startIndex
        while let tok = nextToken(in: text, from: cursor) {
            result.append(tok.value)
            cursor = tok.endIndex
        }
        return result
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
            // GUI app binaries & helpers inside .app/Contents/MacOS act as process-tree boundaries
            // (excluding Python.framework's embedded Python.app interpreter bundle).
            if execPath.contains(".app/contents/macos/") && !execPath.contains("python.framework/") {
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

    static func usesNodeStdout(_ command: String?) -> Bool {
        guard var command else { return false }
        if command.count > 2, command.first == command.last,
           command.first == "'" || command.first == "\"" {
            command = unwrapSingleQuotedPackageManagerTitle(command) ?? command
        }
        // Check command positions, including "cd app && npm run build" and env prefixes.
        for segment in command.split(whereSeparator: { ";&|\n".contains($0) }) {
            let tokens = tokenize(String(segment))
            for (index, token) in tokens.enumerated() {
                let base = (token as NSString).lastPathComponent.lowercased()
                if isEnvAssignmentToken(token) || ["env", "exec", "command"].contains(base) { continue }
                if ["sh", "zsh", "bash", "dash"].contains(base),
                   index + 2 < tokens.count, tokens[index + 1].hasSuffix("c") {
                    if usesNodeStdout(tokens[index + 2]) { return true }
                }
                if isNodeExecutable(token) || ["npm", "npx", "npm-cli.js", "npx-cli.js"].contains(base)
                    || nodeModulesBinName(from: token) != nil { return true }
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

    public static func isPackageManagerCommand(_ command: String?) -> Bool {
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

    private static func isCompletePackageManagerCommand(_ command: String?) -> Bool {
        guard let command else {
            return false
        }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let first = nextToken(in: trimmed, from: trimmed.startIndex) else {
            return false
        }
        let base = URL(fileURLWithPath: first.value).lastPathComponent.lowercased()
        guard packageManagerNames.contains(base) else {
            return false
        }
        // Require at least a subcommand/script token; bare `"npm"` should still fall back to RunnerEnvironment.
        return nextToken(in: trimmed, from: first.endIndex) != nil
    }

    private static func firstValidRunnerEnvironment(
        _ candidates: [RunnerEnvironment?]
    ) -> RunnerEnvironment? {
        for candidate in candidates {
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
        var tier = classify(process: sample.process, workspaceMatch: workspaceMatch)
        let workspacePath = workspaceMatch?.worktree.path
        let processCwd = root.workingDirectory ?? sample.process.workingDirectory
        let processDirOverride = processCwd.flatMap { preferences.restartCommand(forWorkspace: $0) }
        let workspaceOverride = (processDirOverride == nil)
            ? workspacePath.flatMap { preferences.restartCommand(forWorkspace: $0) }
            : nil
        let overrideCmd = processDirOverride ?? workspaceOverride
        let effectiveCommand = overrideCmd ?? root.command
        let effectiveCwd: String?
        if workspaceOverride != nil {
            effectiveCwd = workspacePath ?? processCwd
        } else {
            effectiveCwd = processCwd ?? workspacePath
        }

        if tier == .systemNoise,
           ProcessTreeResolver.isPackageManagerCommand(effectiveCommand),
           !explicitSystemNoiseNames.contains(sample.process.name.lowercased()) {
            tier = .unattachedDev
        }

        let displayProcessName: String
        if let rootName = root.rootProcessName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rootName.isEmpty {
            displayProcessName = rootName
        } else {
            displayProcessName = sample.process.name
        }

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
            processName: displayProcessName,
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
