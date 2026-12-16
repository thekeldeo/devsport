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
        "devsport",
        "devsportapp",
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
                if isScriptFileShell(parent) {
                    // Preserve script-file shells (e.g. `/bin/bash ./run-local.sh rest-api`);
                    // subsequent hops will stop at interactive shells or boundary `-lic` shells.
                } else {
                    guard isWalkableIntermediateSubshell(
                        parent,
                        selfPID: selfPID,
                        visited: visited,
                        lookup: lookup
                    ) else {
                        break
                    }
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
        if current.pid != leaf.pid || usedRunnerEnvFallback || wasNormalized || isWorkspaceShellScriptCommand(resolvedCmd) {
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

        let scriptBase = lastPathComponent(of: second.value).lowercased()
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
        if let scriptName = conciseScriptDisplayName(fromTokens: effectiveTokens) {
            return scriptName
        }

        let firstBase = lastPathComponent(of: effectiveTokens[0])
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
        commandsAreEquivalent(lhs, lhsWorkingDirectory: nil, rhs, rhsWorkingDirectory: nil)
    }

    /// Working-directory-aware command equivalence, normalizing shell-prefixed script invocations
    /// and resolving relative script paths (such as `./local-minio/start-minio.sh` vs `./start-minio.sh`
    /// inside a subdirectory) when working directories are supplied.
    public static func commandsAreEquivalent(
        _ lhs: String?,
        lhsWorkingDirectory: String?,
        _ rhs: String?,
        rhsWorkingDirectory: String?
    ) -> Bool {
        guard let normL = PortHistoryItem.normalizeCommand(lhs),
              let normR = PortHistoryItem.normalizeCommand(rhs) else {
            return false
        }
        if normL == normR {
            return true
        }
        guard let canonL = canonicalComparableCommand(normL, workingDirectory: lhsWorkingDirectory),
              let canonR = canonicalComparableCommand(normR, workingDirectory: rhsWorkingDirectory) else {
            return false
        }
        return canonL == canonR
    }

    /// Returns true when the command invokes a `.sh`/`.bash`/`.zsh` script directly or via a shell interpreter.
    public static func isWorkspaceShellScriptCommand(_ command: String?) -> Bool {
        guard let command else { return false }
        let tokens = strippingLeadingEnvAssignments(tokenize(command))
        guard !tokens.isEmpty else { return false }
        return parseScriptFileInvocation(fromTokens: tokens) != nil
    }

    /// Resolves the canonical script file path when the command invokes a `.sh`/`.bash`/`.zsh` script.
    public static func resolvedScriptPath(in command: String?, workingDirectory: String?) -> String? {
        guard let command else { return nil }
        let tokens = strippingLeadingEnvAssignments(tokenize(command))
        guard let parsed = parseScriptFileInvocation(fromTokens: tokens) else {
            return nil
        }
        return canonicalScriptToken(parsed.scriptToken, workingDirectory: workingDirectory, resolveRelativeWithoutCwd: false)
    }

    /// Unwraps login/inline shell wrappers generated by `ProcessSupervisor`
    /// (such as `/bin/zsh -lic "exec 1>&3 3>&-; export PATH=\"...\"; ./run-local.sh rest-api"`).
    public static func unwrapShellCommandWrapper(_ command: String) -> String {
        var current = command.trimmingCharacters(in: .whitespacesAndNewlines)
        for _ in 0..<4 {
            if let first = nextToken(in: current, from: current.startIndex) {
                let shellBase = lastPathComponent(of: first.value)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
                    .lowercased()
                if shellInterpreterNames.contains(shellBase) {
                    let tokens = tokenize(current)
                    if tokens.count >= 3 {
                        var flagIndex = 1
                        var inlinePayload: String?
                        while flagIndex < tokens.count {
                            let tok = tokens[flagIndex]
                            if tok == "--" {
                                break
                            }
                            if tok.hasPrefix("-"), !tok.hasPrefix("--"), tok.dropFirst().contains("c") {
                                if flagIndex + 1 < tokens.count {
                                    inlinePayload = tokens[flagIndex + 1]
                                }
                                break
                            }
                            if isShellOptionWithArg(tok) {
                                flagIndex += 2
                                continue
                            }
                            if tok.hasPrefix("-") {
                                flagIndex += 1
                                continue
                            }
                            break
                        }
                        if let payload = inlinePayload?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !payload.isEmpty {
                            current = stripSupervisorSetupStatements(payload)
                            continue
                        }
                    }
                }
            }
            let stripped = stripSupervisorSetupStatements(current)
            if stripped != current {
                current = stripped
                continue
            }
            break
        }
        return current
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
        let binDir = (exe as NSString).deletingLastPathComponent
        let systemBins: Set<String> = ["/usr/bin", "/bin", "/usr/sbin", "/sbin", "/"]
        guard !binDir.isEmpty, !systemBins.contains(binDir) else { return nil }
        return binDir
    }

    private static func canonicalComparableCommand(_ raw: String, workingDirectory: String? = nil) -> String? {
        let normalized = normalizeRunnerCommand(raw)
        let tokens = strippingLeadingEnvAssignments(tokenize(normalized))
        guard !tokens.isEmpty else { return nil }

        if let parsedScript = parseScriptFileInvocation(fromTokens: tokens) {
            let canonicalScript = canonicalScriptToken(
                parsedScript.scriptToken,
                workingDirectory: workingDirectory,
                resolveRelativeWithoutCwd: true
            )
            var result = [canonicalScript]
            result.append(contentsOf: parsedScript.trailingArgs)
            return result.joined(separator: " ")
        }

        var effective = tokens
        let baseExe = lastPathComponent(of: effective[0]).lowercased()
        guard !baseExe.isEmpty else { return nil }
        effective[0] = baseExe
        return effective.joined(separator: " ")
    }

    private static func packageDirectory(from packageJSONPath: String?) -> String? {
        guard let pkgPath = packageJSONPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !pkgPath.isEmpty else {
            return nil
        }
        let pkgDir = (pkgPath as NSString).deletingLastPathComponent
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
        let manager = lastPathComponent(of: tokens[0]).lowercased()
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
        let base = lastPathComponent(of: first.value).lowercased()
        guard packageManagerNames.contains(base) else { return nil }
        return inner
    }

    private static func resolveDisplayName(
        forRootProcess root: RawProcessInfo,
        resolvedCommand: String?
    ) -> String {
        if let cmd = resolvedCommand {
            let tokens = strippingLeadingEnvAssignments(tokenize(cmd))
            if let runnerName = conciseRunnerDisplayName(fromTokens: tokens) {
                return runnerName
            }
            if let scriptName = conciseScriptDisplayName(fromTokens: tokens) {
                return scriptName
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

    private static let shellInterpreterNames: Set<String> = [
        "sh", "bash", "zsh", "dash", "ksh"
    ]

    private static let scriptFileExtensions: Set<String> = [
        "sh", "bash", "zsh"
    ]

    private static func isScriptFileToken(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("-") else { return false }
        let fileName = lastPathComponent(of: trimmed).lowercased()
        guard !fileName.isEmpty, !fileName.hasPrefix(".") else { return false }
        let ext = pathExtension(of: fileName)
        return scriptFileExtensions.contains(ext)
    }

    private static func parseScriptFileInvocation(
        fromTokens tokens: [String]
    ) -> (scriptToken: String, trailingArgs: [String])? {
        guard let first = tokens.first else { return nil }
        if isScriptFileToken(first) {
            return (first, Array(tokens.dropFirst()))
        }

        // Do not treat interactive/login shells (e.g. "-zsh") as script-file shells.
        guard !first.hasPrefix("-") else { return nil }
        let base = lastPathComponent(of: first).lowercased()
        guard shellInterpreterNames.contains(base) else { return nil }

        var idx = 1
        while idx < tokens.count {
            let tok = tokens[idx]
            if tok == "--" {
                idx += 1
                break
            }
            if tok.hasPrefix("-") || tok.hasPrefix("+") {
                if !tok.hasPrefix("--") && tok.hasPrefix("-") && tok.dropFirst().contains("c") {
                    // Inline script shell (`sh -c ...` / `zsh -lic ...`)
                    return nil
                }
                if isShellOptionWithArg(tok) {
                    idx += 2
                    continue
                }
                idx += 1
                continue
            }
            break
        }

        guard idx < tokens.count else { return nil }
        let candidate = tokens[idx]
        guard isScriptFileToken(candidate) else { return nil }
        return (candidate, Array(tokens[(idx + 1)...]))
    }

    private static func conciseScriptDisplayName(fromTokens tokens: [String]) -> String? {
        guard let parsed = parseScriptFileInvocation(fromTokens: tokens) else { return nil }
        let base = lastPathComponent(of: parsed.scriptToken)
        guard !base.isEmpty else { return nil }
        if let firstArg = parsed.trailingArgs.first, !firstArg.hasPrefix("-") {
            return "\(base) \(firstArg)"
        }
        return base
    }

    private static func strippingLeadingEnvAssignments(_ tokens: [String]) -> [String] {
        var idx = 0
        while idx < tokens.count && isEnvAssignmentToken(tokens[idx]) {
            idx += 1
        }
        return Array(tokens[idx...])
    }

    private static func canonicalScriptToken(
        _ token: String,
        workingDirectory: String?,
        resolveRelativeWithoutCwd: Bool
    ) -> String {
        if token.hasPrefix("/") {
            return CanonicalPath.resolve(token)
        }
        if let cwd = workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines), !cwd.isEmpty {
            let joined: String
            if token == "." {
                joined = cwd
            } else if token.hasPrefix("./") {
                let rest = token.dropFirst(2)
                joined = cwd.hasSuffix("/") ? "\(cwd)\(rest)" : "\(cwd)/\(rest)"
            } else {
                joined = cwd.hasSuffix("/") ? "\(cwd)\(token)" : "\(cwd)/\(token)"
            }
            return CanonicalPath.resolve(joined)
        }
        guard resolveRelativeWithoutCwd else {
            return token
        }
        var cleaned = token
        while cleaned.hasPrefix("./") {
            cleaned = String(cleaned.dropFirst(2))
        }
        return cleaned
    }

    private static func isShellOptionWithArg(_ tok: String) -> Bool {
        guard !tok.hasPrefix("--"), tok.count >= 2, (tok.hasPrefix("-") || tok.hasPrefix("+")) else {
            return false
        }
        return tok.last == "o"
    }

    private static func stripSupervisorSetupStatements(_ command: String) -> String {
        var remainder = command.trimmingCharacters(in: .whitespacesAndNewlines)
        while !remainder.isEmpty {
            if remainder.hasPrefix("exec 1>&3 3>&-;") {
                remainder = String(remainder.dropFirst("exec 1>&3 3>&-;".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                continue
            }
            if remainder.hasPrefix("export PATH=") {
                if let semi = remainder.firstIndex(of: ";") {
                    remainder = String(remainder[remainder.index(after: semi)...])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    continue
                }
            }
            break
        }
        return remainder
    }

    private static func conciseRunnerDisplayName(fromTokens tokens: [String]) -> String? {
        guard let first = tokens.first else { return nil }
        let manager = lastPathComponent(of: first).lowercased()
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

    static func isEnvAssignmentToken(_ token: String) -> Bool {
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
        let base = lastPathComponent(of: path).trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? nil : base
    }

    static func tokenize(_ text: String) -> [String] {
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
            let base = lastPathComponent(of: execPath)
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
            let base = lastPathComponent(of: execPath)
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
            if isScriptFileShell(parent) {
                return true
            }
            return isWalkableIntermediateSubshell(
                parent,
                selfPID: selfPID,
                visited: visited.union([proc.pid]),
                lookup: lookup
            )
        }
        return true
    }

    private static func isScriptFileShell(_ proc: RawProcessInfo) -> Bool {
        guard isShellProcess(proc) else { return false }
        let trimmedName = proc.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.hasPrefix("-") else { return false }
        guard let cmd = proc.commandLine else { return false }
        let tokens = strippingLeadingEnvAssignments(tokenize(cmd))
        guard let first = tokens.first, !first.hasPrefix("-") else { return false }
        let base = lastPathComponent(of: first).lowercased()
        guard shellInterpreterNames.contains(base) else { return false }
        return parseScriptFileInvocation(fromTokens: tokens) != nil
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

    static func lastPathComponent(of path: String) -> String {
        guard !path.isEmpty else { return "" }
        let trimmed: Substring
        if path.hasSuffix("/"), path.count > 1 {
            if let lastNonSlash = path.lastIndex(where: { $0 != "/" }) {
                trimmed = path[...lastNonSlash]
            } else {
                return "/"
            }
        } else {
            trimmed = path[...]
        }
        if let slash = trimmed.lastIndex(of: "/") {
            return String(trimmed[trimmed.index(after: slash)...])
        }
        return String(trimmed)
    }

    private static func pathExtension(of fileName: String) -> String {
        let base = lastPathComponent(of: fileName)
        guard let dot = base.lastIndex(of: "."), dot > base.startIndex else { return "" }
        return String(base[base.index(after: dot)...])
    }

    private static func isNodeExecutable(_ token: String) -> Bool {
        let base = lastPathComponent(of: token).lowercased()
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
        let base = lastPathComponent(of: first.value).lowercased()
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
        let base = lastPathComponent(of: first.value).lowercased()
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
            let base = ProcessTreeResolver.lastPathComponent(of: execPath).lowercased()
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

    private static let hostDatabaseNames: Set<String> = [
        "postgres",
        "postmaster",
        "pg_ctl",
        "pgbouncer",
        "mysqld",
        "mariadbd",
        "redis-server",
        "redis-sentinel",
        "valkey-server",
        "keydb-server",
        "dragonfly",
        "memcached",
        "mongod",
        "mongos",
        "clickhouse",
        "clickhouse-server",
        "minio",
        "cockroach",
        "influxd",
        "qdrant",
        "meilisearch",
        "typesense-server",
        "surreal",
        "etcd",
        "duckdb",
        "cassandra",
        "neo4j"
    ]

    private static let hostDatabaseVersionPrefixes: [String] = [
        "postgres",
        "postmaster",
        "mysqld",
        "mariadbd",
        "redis-server",
        "valkey-server",
        "keydb-server",
        "mongod",
        "clickhouse",
        "minio",
        "cockroach",
        "influxd",
        "qdrant",
        "meilisearch",
        "typesense-server",
        "surreal",
        "etcd",
        "duckdb"
    ]

    private static let hostDatabaseCommandMarkers: [String] = [
        "org.neo4j",
        "elasticsearch",
        "opensearch",
        "org.apache.cassandra"
    ]

    private static let dockerDatabaseServiceTokens: Set<String> = [
        "db",
        "database",
        "postgres",
        "postgresql",
        "pg",
        "pgvector",
        "timescaledb",
        "postgis",
        "mysql",
        "mariadb",
        "redis",
        "valkey",
        "keydb",
        "dragonfly",
        "memcached",
        "mongo",
        "mongodb",
        "clickhouse",
        "minio",
        "cockroach",
        "cockroachdb",
        "qdrant",
        "meilisearch",
        "typesense",
        "influxdb",
        "neo4j",
        "cassandra",
        "etcd",
        "surrealdb",
        "elasticsearch",
        "opensearch"
    ]

    private static let dockerDatabaseImageTokens: Set<String> = [
        "postgres",
        "postgresql",
        "postgis",
        "timescaledb",
        "pgvector",
        "mysql",
        "mariadb",
        "percona",
        "redis",
        "valkey",
        "keydb",
        "dragonfly",
        "memcached",
        "mongo",
        "mongodb",
        "clickhouse",
        "minio",
        "cockroach",
        "cockroachdb",
        "qdrant",
        "meilisearch",
        "typesense",
        "influxdb",
        "neo4j",
        "cassandra",
        "etcd",
        "surrealdb",
        "elasticsearch",
        "opensearch",
        "duckdb"
    ]

    private static let unambiguousDatabasePorts: Set<UInt16> = [
        5432, 3306, 33060, 6379, 6380, 27017, 27018, 27019,
        1433, 1521, 9042, 8123, 26257, 7687, 11211, 9200,
        6333, 6334, 7700, 8086, 2379
    ]

    private static let hostAIAgentNames: Set<String> = [
        "claude",
        "claude-code",
        "codex",
        "codex-cli",
        "codex-app-server",
        "gemini",
        "gemini-cli",
        "opencode",
        "aider",
        "goose",
        "goosed",
        "cursor-agent",
        "cursor-server",
        "copilot-agent",
        "copilot-language-server",
        "ollama",
        "llama-server",
        "llama-cli",
        "lms",
        "lmstudio",
        "litellm",
        "vllm",
        "local-ai",
        "openclaw",
        "openhands",
        "fastmcp",
        "mcp-proxy",
        "mcp-remote",
        "supergateway",
        "kiro",
        "droid",
        "amp",
        "codeium_language_server",
        "mcp-server",
        "mlx_lm.server",
        "open-webui"
    ]

    private static let hostAIAgentBinaryPrefixes: [String] = [
        "language_server_macos",
        "mcp-server-",
        "mcp_server_"
    ]

    private static let hostAIAgentBundlePathMarkers: [String] = [
        "/applications/claude.app/",
        "/application support/claude/",
        "/applications/codex.app/",
        "/applications/cursor.app/",
        "/applications/windsurf.app/",
        "/applications/antigravity.app/",
        "/applications/lm studio.app/",
        "/applications/jan.app/",
        "/applications/kiro.app/"
    ]

    private static let hostAIAgentPackageMarkers: [String] = [
        "@anthropic-ai/claude-code",
        "@openai/codex",
        "@google/gemini-cli",
        "@github/copilot",
        "@modelcontextprotocol/",
        "@sourcegraph/amp",
        "@opencode-ai/",
        "@kilocode/",
        "claude-code",
        "mcp-server",
        "fastmcp",
        "mlx_lm.server",
        "vllm.entrypoints",
        "open-webui",
        "openhands"
    ]

    private static let aiAgentLauncherNames: Set<String> = [
        "node",
        "nodejs",
        "npx",
        "bun",
        "bunx",
        "pnpm",
        "pnpx",
        "yarn",
        "npm",
        "uv",
        "uvx",
        "python",
        "python3"
    ]

    private static let dockerAIAgentServiceTokens: Set<String> = [
        "ollama",
        "open-webui",
        "openwebui",
        "vllm",
        "litellm",
        "localai",
        "openhands",
        "anythingllm",
        "mcp",
        "mcp-server",
        "mcp-proxy"
    ]

    private static let dockerAIAgentImageTokens: Set<String> = [
        "ollama",
        "open-webui",
        "openwebui",
        "vllm",
        "litellm",
        "localai",
        "openhands",
        "anythingllm",
        "librechat",
        "lobechat",
        "flowise",
        "langflow"
    ]

    private static let unambiguousAIAgentPorts: Set<UInt16> = [
        11434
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

    public static func isHostDatabaseProcess(
        name: String?,
        executablePath: String?,
        commandLine: String?
    ) -> Bool {
        if let execPath = executablePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !execPath.isEmpty {
            let base = ProcessTreeResolver.lastPathComponent(of: execPath).lowercased()
            if matchesHostDatabaseBinaryName(base) {
                return true
            }
        }
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            let lowerName = name.lowercased()
            if matchesHostDatabaseBinaryName(lowerName) {
                return true
            }
        }
        if let commandLine = commandLine?.trimmingCharacters(in: .whitespacesAndNewlines),
           !commandLine.isEmpty {
            let lowerCmd = commandLine.lowercased()
            for marker in hostDatabaseCommandMarkers where lowerCmd.contains(marker) {
                return true
            }
            let normalized = ProcessTreeResolver.normalizeRunnerCommand(commandLine)
            for token in normalized.split(whereSeparator: \.isWhitespace) {
                let rawTok = String(token)
                if rawTok.contains("=") && !rawTok.hasPrefix("/") && !rawTok.hasPrefix(".") {
                    continue
                }
                let base = ProcessTreeResolver.lastPathComponent(of: rawTok).lowercased()
                if matchesHostDatabaseBinaryName(base) {
                    return true
                }
                break
            }
        }
        return false
    }

    public static func isDatabaseContainer(
        serviceName: String?,
        imageName: String?,
        publishedPorts: [UInt16] = []
    ) -> Bool {
        if publishedPorts.contains(where: { unambiguousDatabasePorts.contains($0) }) {
            return true
        }
        if let serviceName {
            for token in databaseIdentifierTokens(serviceName) where dockerDatabaseServiceTokens.contains(token) {
                return true
            }
        }
        if let imageName {
            let strippedImage = stripContainerImageRegistryAndTag(imageName)
            for token in databaseIdentifierTokens(strippedImage) where dockerDatabaseImageTokens.contains(token) {
                return true
            }
        }
        return false
    }

    public static func isDatabasePort(_ port: ListeningPort) -> Bool {
        if port.source == .composeService {
            return isDatabaseContainer(
                serviceName: port.composeServiceName ?? port.processName,
                imageName: port.containerImageName,
                publishedPorts: [port.port]
            )
        }
        if isDockerPort(port) {
            return false
        }
        return isHostDatabaseProcess(
            name: port.processName,
            executablePath: port.executablePath,
            commandLine: port.rootCommand
        )
    }

    public static func isHostAIAgentProcess(
        name: String?,
        executablePath: String?,
        commandLine: String?
    ) -> Bool {
        if let execPath = executablePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !execPath.isEmpty {
            if matchesHostAIAgentPath(execPath) {
                return true
            }
            let base = ProcessTreeResolver.lastPathComponent(of: execPath).lowercased()
            if matchesHostAIAgentBinaryName(base) {
                return true
            }
        }
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            if matchesHostAIAgentBinaryName(name.lowercased()) {
                return true
            }
        }
        if let commandLine = commandLine?.trimmingCharacters(in: .whitespacesAndNewlines),
           !commandLine.isEmpty {
            let normalized = ProcessTreeResolver.normalizeRunnerCommand(commandLine)
            let tokens = ProcessTreeResolver.tokenize(normalized)
            if matchesHostAIAgentCommandTokens(tokens) {
                return true
            }
        }
        return false
    }

    public static func isAIAgentContainer(
        serviceName: String?,
        imageName: String?,
        publishedPorts: [UInt16] = []
    ) -> Bool {
        if publishedPorts.contains(where: { unambiguousAIAgentPorts.contains($0) }) {
            return true
        }
        if let serviceName {
            for token in aiContainerIdentifierTokens(serviceName) where dockerAIAgentServiceTokens.contains(token) {
                return true
            }
        }
        if let imageName {
            let strippedImage = stripContainerImageRegistryAndTag(imageName)
            for token in aiContainerIdentifierTokens(strippedImage) where dockerAIAgentImageTokens.contains(token) {
                return true
            }
        }
        return false
    }

    public static func isAIAgentPort(_ port: ListeningPort) -> Bool {
        if port.source == .composeService {
            if isDatabasePort(port) {
                return false
            }
            return isAIAgentContainer(
                serviceName: port.composeServiceName ?? port.processName,
                imageName: port.containerImageName,
                publishedPorts: [port.port]
            )
        }
        if isDockerPort(port) {
            return false
        }
        if isHostDatabaseProcess(
            name: port.processName,
            executablePath: port.executablePath,
            commandLine: port.rootCommand
        ) {
            return false
        }
        return isHostAIAgentProcess(
            name: port.processName,
            executablePath: port.executablePath,
            commandLine: port.rootCommand
        )
    }

    public static func tab(for port: ListeningPort) -> RuntimeTab {
        if port.source == .composeService {
            if isDatabasePort(port) {
                return .databases
            }
            if isAIAgentPort(port) {
                return .aiAgents
            }
            return .docker
        }
        if isDockerPort(port) {
            return .docker
        }
        if isHostDatabaseProcess(
            name: port.processName,
            executablePath: port.executablePath,
            commandLine: port.rootCommand
        ) {
            return .databases
        }
        if isHostAIAgentProcess(
            name: port.processName,
            executablePath: port.executablePath,
            commandLine: port.rootCommand
        ) {
            return .aiAgents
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
        if pidPorts.contains(where: { tab(for: $0) == .databases }) ||
            isHostDatabaseProcess(
                name: process.name,
                executablePath: process.executablePath,
                commandLine: process.commandLine
            ) {
            return .databases
        }
        if pidPorts.contains(where: { tab(for: $0) == .aiAgents }) ||
            isHostAIAgentProcess(
                name: process.name,
                executablePath: process.executablePath,
                commandLine: process.commandLine
            ) {
            return .aiAgents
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
            .map { ($0 as NSString).lastPathComponent.lowercased() } ?? lowerName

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

        if isHostDatabaseProcess(
            name: process.name,
            executablePath: process.executablePath,
            commandLine: process.commandLine
        ) {
            return .unattachedDev
        }

        if ProcessTreeResolver.isWorkspaceShellScriptCommand(process.commandLine),
           RuntimeStore.isProjectFolderPath(process.workingDirectory) {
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

        let leafBaseExec = sample.process.executablePath
            .map { ($0 as NSString).lastPathComponent.lowercased() } ?? sample.process.name.lowercased()
        let isExplicitNoise = explicitSystemNoiseNames.contains(sample.process.name.lowercased())
            || explicitSystemNoiseNames.contains(leafBaseExec)

        if tier == .systemNoise, !isExplicitNoise {
            if ProcessTreeResolver.isPackageManagerCommand(effectiveCommand) {
                tier = .unattachedDev
            } else if ProcessTreeResolver.isWorkspaceShellScriptCommand(effectiveCommand),
                      RuntimeStore.isProjectFolderPath(effectiveCwd) {
                tier = .unattachedDev
            }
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

    private static func matchesHostDatabaseBinaryName(_ lowerName: String) -> Bool {
        if hostDatabaseNames.contains(lowerName) {
            return true
        }
        for prefix in hostDatabaseVersionPrefixes {
            if lowerName.hasPrefix(prefix) {
                let suffix = lowerName.dropFirst(prefix.count)
                if !suffix.isEmpty && suffix.allSatisfy({ $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" }) {
                    return true
                }
            }
        }
        return false
    }

    private static func stripContainerImageRegistryAndTag(_ rawImage: String) -> String {
        let withoutDigest = rawImage.split(separator: "@", maxSplits: 1).first.map(String.init) ?? rawImage
        let lastSlash = withoutDigest.lastIndex(of: "/")
        let lastColon = withoutDigest.lastIndex(of: ":")
        let withoutTag: String
        if let lastColon, lastSlash == nil || lastColon > lastSlash! {
            withoutTag = String(withoutDigest[..<lastColon])
        } else {
            withoutTag = withoutDigest
        }
        let segments = withoutTag.split(separator: "/").map(String.init)
        if segments.count > 1, segments[0].contains(".") || segments[0].contains(":") || segments[0] == "localhost" {
            return segments.dropFirst().joined(separator: "/")
        }
        return withoutTag
    }

    private static func databaseIdentifierTokens(_ raw: String) -> [String] {
        raw.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .compactMap { part in
                guard !part.isEmpty else { return nil }
                var trimmed = part
                while trimmed.count > 1, trimmed.last?.isNumber == true {
                    trimmed.removeLast()
                }
                return trimmed
            }
    }

    private static func matchesHostAIAgentBinaryName(_ lowerName: String) -> Bool {
        if hostAIAgentNames.contains(lowerName) {
            return true
        }
        return hostAIAgentBinaryPrefixes.contains { lowerName.hasPrefix($0) }
    }

    private static func matchesHostAIAgentPath(_ path: String) -> Bool {
        let lowerPath = path.lowercased()
        return hostAIAgentBundlePathMarkers.contains { lowerPath.contains($0) }
    }

    private static func isAIAgentLauncher(_ lowerBase: String) -> Bool {
        if aiAgentLauncherNames.contains(lowerBase) {
            return true
        }
        for prefix in ["python3.", "python2.", "node"] {
            if lowerBase.hasPrefix(prefix) {
                let suffix = lowerBase.dropFirst(prefix.count)
                if !suffix.isEmpty && suffix.allSatisfy({ $0.isNumber || $0 == "." || $0 == "-" }) {
                    return true
                }
            }
        }
        return false
    }

    private static func matchesHostAIAgentPackageToken(_ token: String) -> Bool {
        let lower = token.lowercased()
        guard !lower.isEmpty else { return false }
        if lower.hasPrefix("@") {
            return hostAIAgentPackageMarkers.contains { lower.contains($0) }
        }
        if lower.contains("/node_modules/")
            || lower.contains("/site-packages/")
            || lower.contains("/.venv/")
            || lower.contains("/.npm/")
            || lower.contains("/.cache/uv/") {
            return hostAIAgentPackageMarkers.contains { lower.contains($0) }
        }
        if !lower.contains("/") {
            return hostAIAgentPackageMarkers.contains { marker in
                lower == marker
                    || lower.hasPrefix(marker + "@")
                    || lower.hasPrefix(marker + ".")
                    || lower.hasPrefix(marker + "-")
                    || lower.hasPrefix(marker + "_")
            }
        }
        return false
    }

    private static func matchesHostAIAgentCommandTokens(_ tokens: [String]) -> Bool {
        var idx = 0
        while idx < tokens.count {
            let tok = tokens[idx]
            let base = ProcessTreeResolver.lastPathComponent(of: tok).lowercased()
            if ProcessTreeResolver.isEnvAssignmentToken(tok) || ["env", "exec", "command", "nohup"].contains(base) {
                idx += 1
                continue
            }
            if tok.hasPrefix("-") {
                idx += 1
                continue
            }
            break
        }
        guard idx < tokens.count else { return false }

        let leading = tokens[idx]
        let leadingBase = ProcessTreeResolver.lastPathComponent(of: leading).lowercased()

        if matchesHostAIAgentPath(leading) || matchesHostAIAgentBinaryName(leadingBase) {
            return true
        }

        // Unwrap `disclaimer ... -- <target> ...`
        if leadingBase == "disclaimer",
           let dashIndex = tokens[(idx + 1)...].firstIndex(of: "--"),
           dashIndex + 1 < tokens.count {
            return matchesHostAIAgentCommandTokens(Array(tokens[(dashIndex + 1)...]))
        }

        // Unwrap runtime / package launchers (`node`, `npx`, `bunx`, `uvx`, `python3`, ...)
        if isAIAgentLauncher(leadingBase) {
            let valueFlags: Set<String> = [
                "-m", "-p", "--package", "--from", "--with",
                "-c", "-C", "--prefix", "--directory", "--cwd", "--filter",
                "--python", "-r", "--require", "--loader", "--import", "--user-agent"
            ]
            let inspectValueFlags: Set<String> = ["-m", "-p", "--package", "--from", "--with"]
            let launcherSubcommands: Set<String> = ["exec", "dlx", "x", "run"]

            var argIdx = idx + 1
            while argIdx < tokens.count {
                let arg = tokens[argIdx]
                if arg == "--" {
                    argIdx += 1
                    continue
                }
                if arg.hasPrefix("-") {
                    let flagName = arg.split(separator: "=", maxSplits: 1).first.map(String.init) ?? arg
                    if arg.contains("="), inspectValueFlags.contains(flagName),
                       let value = arg.split(separator: "=", maxSplits: 1).last.map(String.init),
                       matchesHostAIAgentPackageToken(value) {
                        return true
                    }
                    if !arg.contains("="), valueFlags.contains(arg), argIdx + 1 < tokens.count {
                        let flagVal = tokens[argIdx + 1]
                        if inspectValueFlags.contains(arg) && (
                            matchesHostAIAgentPath(flagVal)
                                || matchesHostAIAgentBinaryName(ProcessTreeResolver.lastPathComponent(of: flagVal).lowercased())
                                || matchesHostAIAgentPackageToken(flagVal)
                        ) {
                            return true
                        }
                        argIdx += 2
                        continue
                    }
                    argIdx += 1
                    continue
                }

                let argBase = ProcessTreeResolver.lastPathComponent(of: arg).lowercased()
                if launcherSubcommands.contains(argBase) && arg == argBase {
                    argIdx += 1
                    continue
                }

                if matchesHostAIAgentPath(arg)
                    || matchesHostAIAgentBinaryName(argBase)
                    || matchesHostAIAgentPackageToken(arg) {
                    return true
                }
                break
            }
        }

        return false
    }

    private static func aiContainerIdentifierTokens(_ raw: String) -> [String] {
        let hyphenAndAlnum = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        let hyphenSegments = raw.lowercased()
            .components(separatedBy: hyphenAndAlnum.inverted)
            .filter { !$0.isEmpty }
        var result: [String] = []
        for segment in hyphenSegments {
            result.append(segment)
            if let lastHyphen = segment.lastIndex(of: "-") {
                let suffix = segment[segment.index(after: lastHyphen)...]
                if !suffix.isEmpty && suffix.allSatisfy(\.isNumber) {
                    result.append(String(segment[..<lastHyphen]))
                }
            }
            result.append(contentsOf: databaseIdentifierTokens(segment))
        }
        return result
    }
}
