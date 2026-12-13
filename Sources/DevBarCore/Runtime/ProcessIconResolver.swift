import Foundation

public enum ProcessIconKind: String, CaseIterable, Equatable, Hashable, Sendable {
    // Runtimes
    case node
    case bun
    case deno
    case python
    case go
    case java
    case rust
    case ruby
    case php
    case dotnet
    case elixir

    // Package managers
    case npm
    case pnpm
    case yarn

    // Build & web tools
    case vite
    case nextjs
    case webpack
    case esbuild

    // Databases & storage
    case postgres
    case mysql
    case mongodb
    case redis
    case clickhouse
    case minio

    // Infrastructure
    case docker
    case nginx
    case caddy
    case traefik
    case tunnel
    case kubernetes

    // Fallbacks
    case app
    case terminal

    public var accessibilityLabel: String {
        switch self {
        case .node: return "Node.js"
        case .bun: return "Bun"
        case .deno: return "Deno"
        case .python: return "Python"
        case .go: return "Go"
        case .java: return "Java"
        case .rust: return "Rust"
        case .ruby: return "Ruby"
        case .php: return "PHP"
        case .dotnet: return ".NET"
        case .elixir: return "Elixir"
        case .npm: return "npm"
        case .pnpm: return "pnpm"
        case .yarn: return "Yarn"
        case .vite: return "Vite"
        case .nextjs: return "Next.js"
        case .webpack: return "webpack"
        case .esbuild: return "esbuild"
        case .postgres: return "PostgreSQL"
        case .mysql: return "MySQL"
        case .mongodb: return "MongoDB"
        case .redis: return "Redis"
        case .clickhouse: return "ClickHouse"
        case .minio: return "MinIO"
        case .docker: return "Docker"
        case .nginx: return "NGINX"
        case .caddy: return "Caddy"
        case .traefik: return "Traefik"
        case .tunnel: return "Tunnel"
        case .kubernetes: return "Kubernetes"
        case .app: return "Application"
        case .terminal: return "Process"
        }
    }
}

public enum ProcessIconResolver {
    private static let shellNames: Set<String> = [
        "sh", "zsh", "bash", "dash", "ksh", "fish", "nu", "pwsh"
    ]

    private static let transparentWrappers: Set<String> = [
        "exec", "command", "nohup", "time"
    ]

    private static let nodeScriptManagers: [String: ProcessIconKind] = [
        "npm": .npm,
        "npm-cli.js": .npm,
        "npx": .npm,
        "npx-cli.js": .npm,
        "pnpm": .pnpm,
        "pnpm.cjs": .pnpm,
        "pnpm.mjs": .pnpm,
        "yarn": .yarn,
        "yarn.js": .yarn,
        "yarn.cjs": .yarn
    ]

    private static let buildAndWebTools: [String: ProcessIconKind] = [
        "vite": .vite,
        "vite.js": .vite,
        "next": .nextjs,
        "nextjs": .nextjs,
        "next-server": .nextjs,
        "webpack": .webpack,
        "webpack.js": .webpack,
        "webpack-cli": .webpack,
        "webpack-dev-server": .webpack,
        "esbuild": .esbuild
    ]

    private static let exactTokenMap: [String: ProcessIconKind] = [
        // Runtimes
        "node": .node,
        "nodejs": .node,
        "bun": .bun,
        "bunx": .bun,
        "deno": .deno,
        "python": .python,
        "uvicorn": .python,
        "gunicorn": .python,
        "flask": .python,
        "django-admin": .python,
        "poetry": .python,
        "pipenv": .python,
        "uv": .python,
        "celery": .python,
        "pytest": .python,
        "go": .go,
        "air": .go,
        "dlv": .go,
        "java": .java,
        "javac": .java,
        "gradle": .java,
        "gradlew": .java,
        "mvn": .java,
        "mvnw": .java,
        "rust": .rust,
        "rustc": .rust,
        "cargo": .rust,
        "ruby": .ruby,
        "rails": .ruby,
        "bundle": .ruby,
        "bundler": .ruby,
        "puma": .ruby,
        "rake": .ruby,
        "sidekiq": .ruby,
        "php": .php,
        "php-fpm": .php,
        "composer": .php,
        "artisan": .php,
        "dotnet": .dotnet,
        "elixir": .elixir,
        "mix": .elixir,
        "iex": .elixir,
        "beam": .elixir,
        "beam.smp": .elixir,
        "erl": .elixir,

        // Package managers
        "npm": .npm,
        "npx": .npm,
        "pnpm": .pnpm,
        "yarn": .yarn,

        // Build & web tools
        "vite": .vite,
        "next": .nextjs,
        "nextjs": .nextjs,
        "next-server": .nextjs,
        "webpack": .webpack,
        "webpack-dev-server": .webpack,
        "esbuild": .esbuild,

        // Databases & storage
        "postgres": .postgres,
        "postgresql": .postgres,
        "psql": .postgres,
        "pg_ctl": .postgres,
        "postmaster": .postgres,
        "pgvector": .postgres,
        "timescaledb": .postgres,
        "mysql": .mysql,
        "mysqld": .mysql,
        "mariadb": .mysql,
        "mariadbd": .mysql,
        "mongo": .mongodb,
        "mongod": .mongodb,
        "mongos": .mongodb,
        "mongodb": .mongodb,
        "redis": .redis,
        "redis-server": .redis,
        "valkey": .redis,
        "valkey-server": .redis,
        "clickhouse": .clickhouse,
        "clickhouse-server": .clickhouse,
        "minio": .minio,

        // Infrastructure
        "docker": .docker,
        "dockerd": .docker,
        "docker-compose": .docker,
        "containerd": .docker,
        "podman": .docker,
        "colima": .docker,
        "orbstack": .docker,
        "nginx": .nginx,
        "caddy": .caddy,
        "traefik": .traefik,
        "cloudflared": .tunnel,
        "ngrok": .tunnel,
        "bore": .tunnel,
        "frpc": .tunnel,
        "frps": .tunnel,
        "tailscale": .tunnel,
        "localtunnel": .tunnel,
        "kubectl": .kubernetes,
        "k3s": .kubernetes,
        "k9s": .kubernetes,
        "helm": .kubernetes,
        "minikube": .kubernetes,
        "kind": .kubernetes,
        "kubelet": .kubernetes,
        "kube-apiserver": .kubernetes
    ]

    private static let versionedPrefixes: [(prefix: String, kind: ProcessIconKind)] = [
        ("postgresql", .postgres),
        ("postgres", .postgres),
        ("clickhouse", .clickhouse),
        ("mariadb", .mysql),
        ("mysql", .mysql),
        ("mongodb", .mongodb),
        ("mongod", .mongodb),
        ("redis", .redis),
        ("valkey", .redis),
        ("minio", .minio),
        ("python", .python),
        ("nodejs", .node),
        ("node", .node),
        ("bun", .bun),
        ("deno", .deno),
        ("ruby", .ruby),
        ("php", .php),
        ("dotnet", .dotnet),
        ("java", .java),
        ("go", .go)
    ]

    public static func resolve(
        command: String? = nil,
        processName: String? = nil,
        executablePath: String? = nil,
        composeServiceName: String? = nil,
        isDocker: Bool = false
    ) -> ProcessIconKind {
        if let command, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let matched = classifyCommand(command) {
                return matched
            }
        }

        if let composeServiceName, let matched = classifyIdentifier(composeServiceName) {
            return matched
        }

        if let executablePath, let matched = classifyExecutablePath(executablePath) {
            return matched
        }

        if let processName, let matched = classifyIdentifier(processName) {
            return matched
        }

        if isAppBundleExecutable(executablePath) || isAppBundleExecutable(commandPrimaryToken(command)) {
            return .app
        }

        if isDocker {
            return .docker
        }

        return .terminal
    }

    // MARK: - Command Classification

    private static func classifyCommand(_ rawCommand: String) -> ProcessIconKind? {
        let trimmed = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let unquoted = unwrapQuotedWholeCommand(trimmed)
        let segments = splitShellSegments(unquoted)

        for segment in segments {
            let tokens = tokenize(segment)
            if let matched = classifyCommandTokens(tokens, depth: 0) {
                return matched
            }
        }

        return nil
    }

    private static func classifyCommandTokens(_ tokens: [String], depth: Int) -> ProcessIconKind? {
        guard depth < 4 else { return nil }
        var idx = skipLeadingAssignmentsAndShellBuiltins(tokens)
        guard idx < tokens.count else { return nil }

        // Skip wrappers like env, sudo, exec, command, nohup, time, nice.
        while idx < tokens.count {
            let base = basenameLowercased(tokens[idx])
            if isEnvAssignmentToken(tokens[idx]) {
                idx += 1
                continue
            }
            if transparentWrappers.contains(base) {
                idx += 1
                continue
            }
            if base == "env" {
                idx += 1
                while idx < tokens.count {
                    let arg = tokens[idx]
                    if arg == "-u" || arg == "-C" || arg == "-S" || arg == "--chdir" || arg == "--unset" {
                        idx += 2
                    } else if arg.hasPrefix("-") || isEnvAssignmentToken(arg) {
                        idx += 1
                    } else {
                        break
                    }
                }
                continue
            }
            if base == "sudo" {
                idx += 1
                while idx < tokens.count {
                    let arg = tokens[idx]
                    if arg == "-u" || arg == "-g" || arg == "-C" || arg == "-h" || arg == "-p" {
                        idx += 2
                    } else if arg.hasPrefix("-") {
                        idx += 1
                    } else {
                        break
                    }
                }
                continue
            }
            if base == "nice" || base == "timeout" {
                idx += 1
                if base == "nice", idx < tokens.count, tokens[idx] == "-n", idx + 1 < tokens.count {
                    idx += 2
                } else if base == "timeout" {
                    while idx < tokens.count && tokens[idx].hasPrefix("-") {
                        idx += 1
                    }
                    if idx < tokens.count { idx += 1 }
                }
                continue
            }
            break
        }

        guard idx < tokens.count else { return nil }

        let primary = tokens[idx]
        let primaryBase = basenameLowercased(primary)

        // Unwrap inline shell scripts: sh -c "...", zsh -lc "...", bash -c "..."
        if shellNames.contains(primaryBase) || shellNames.contains(primaryBase.trimmingCharacters(in: CharacterSet(charactersIn: "-"))) {
            if let inlineScript = extractInlineShellScript(from: Array(tokens[(idx + 1)...])) {
                if let matched = classifyInlineScript(inlineScript, depth: depth + 1) {
                    return matched
                }
            }
        }

        let remaining = Array(tokens[(idx + 1)...])

        // Node runtime: unwrap npm/pnpm/yarn CLI scripts or node_modules/.bin tools.
        if isNodeExecutable(primaryBase) {
            if let delegated = classifyNodeInvocation(remaining) {
                return delegated
            }
            return .node
        }

        // Package manager runner invocations (e.g. `npx next`, `npx vite`, `pnpm exec vite`).
        if primaryBase == "npx" || primaryBase == "npx-cli.js" {
            if let tool = firstToolMatchInRunnerArgs(remaining, skipRunKeywords: false) {
                return tool
            }
            return .npm
        }

        if primaryBase == "bunx" {
            if let tool = firstToolMatchInRunnerArgs(remaining, skipRunKeywords: false) {
                return tool
            }
            return .bun
        }

        if primaryBase == "pnpm" || primaryBase == "yarn" || primaryBase == "npm" {
            if let delegated = classifyPackageManagerToolInvocation(manager: primaryBase, args: remaining) {
                return delegated
            }
            return exactTokenMap[primaryBase]
        }

        if primaryBase == "docker-entrypoint.sh" || primaryBase == "entrypoint.sh" {
            for arg in remaining {
                if let matched = classifyExecutableToken(arg) {
                    return matched
                }
            }
            return nil
        }

        if let matched = classifyExecutableToken(primary) {
            return matched
        }

        // Wrapper script paths like `./start-minio.sh` or `/scripts/run_postgres.sh`
        if primaryBase.hasSuffix(".sh") || primaryBase.hasSuffix(".bash") || primaryBase.hasSuffix(".zsh") {
            let stem = URL(fileURLWithPath: primaryBase).deletingPathExtension().lastPathComponent
            if let matched = classifyIdentifier(stem) {
                return matched
            }
        }

        return nil
    }

    private static func classifyInlineScript(_ script: String, depth: Int) -> ProcessIconKind? {
        for segment in splitShellSegments(script) {
            let tokens = tokenize(segment)
            if let matched = classifyCommandTokens(tokens, depth: depth) {
                return matched
            }
        }
        return nil
    }

    private static func classifyNodeInvocation(_ args: [String]) -> ProcessIconKind? {
        for arg in args {
            if arg == "--" { continue }
            if arg.hasPrefix("-") { continue }

            let base = basenameLowercased(arg)
            if let manager = nodeScriptManagers[base] {
                return manager
            }
            if let tool = matchBuildOrWebTool(arg) {
                return tool
            }
            if let exact = exactTokenMap[base], exact != .node {
                return exact
            }
            // Check path components inside node_modules (e.g., node_modules/vite/bin/vite.js, node_modules/next/dist/bin/next)
            if let toolFromPath = matchToolInNodeModulesPath(arg) {
                return toolFromPath
            }
            // Stop at the primary JS entry script so flags/arguments after it aren't misclassified.
            break
        }
        return nil
    }

    private static func classifyPackageManagerToolInvocation(manager: String, args: [String]) -> ProcessIconKind? {
        guard let firstNonFlagIndex = args.firstIndex(where: { !$0.hasPrefix("-") && $0 != "--" }) else {
            return nil
        }
        let subcommand = args[firstNonFlagIndex].lowercased()
        // Explicit `exec` / `dlx` runs a binary/tool directly (e.g. `pnpm exec vite`, `pnpm dlx next`).
        if subcommand == "exec" || subcommand == "dlx" {
            let tail = Array(args[(firstNonFlagIndex + 1)...])
            return firstToolMatchInRunnerArgs(tail, skipRunKeywords: false)
        }
        return nil
    }

    private static func firstToolMatchInRunnerArgs(_ args: [String], skipRunKeywords: Bool) -> ProcessIconKind? {
        for arg in args {
            if arg == "--" || arg.hasPrefix("-") { continue }
            if skipRunKeywords && (arg == "run" || arg == "run-script") { continue }
            if let tool = matchBuildOrWebTool(arg) {
                return tool
            }
            if let exact = exactTokenMap[basenameLowercased(arg)] {
                return exact
            }
            break
        }
        return nil
    }

    private static func matchBuildOrWebTool(_ token: String) -> ProcessIconKind? {
        let lower = token.lowercased()
        let base = basenameLowercased(token)
        if let direct = buildAndWebTools[base] {
            return direct
        }
        if lower.contains("/node_modules/.bin/") || lower.hasPrefix("node_modules/.bin/") {
            if let binTool = buildAndWebTools[base] ?? exactTokenMap[base] {
                return binTool
            }
        }
        return nil
    }

    private static func matchToolInNodeModulesPath(_ path: String) -> ProcessIconKind? {
        let components = path.lowercased().split(separator: "/").map(String.init)
        guard let nmIndex = components.lastIndex(of: "node_modules"),
              nmIndex + 1 < components.count else {
            return nil
        }
        var packageName = components[nmIndex + 1]
        if packageName == ".bin", nmIndex + 2 < components.count {
            packageName = components[nmIndex + 2]
        }
        return buildAndWebTools[packageName] ?? nodeScriptManagers[packageName]
    }

    private static func classifyExecutablePath(_ path: String) -> ProcessIconKind? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let base = basenameLowercased(trimmed)
        if let matched = classifyExecutableToken(base) {
            return matched
        }
        return nil
    }

    private static func classifyExecutableToken(_ token: String) -> ProcessIconKind? {
        let base = basenameLowercased(token)
        guard !base.isEmpty else { return nil }

        if let tool = matchBuildOrWebTool(token) {
            return tool
        }
        if let exact = exactTokenMap[base] {
            return exact
        }
        if let versioned = matchVersionedExecutable(base) {
            return versioned
        }
        return nil
    }

    private static func classifyIdentifier(_ raw: String) -> ProcessIconKind? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let direct = classifyExecutableToken(trimmed) {
            return direct
        }

        // Split compound service/process names like `redis-cache`, `my_postgres_db`, `web.nginx`
        let parts = trimmed
            .lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "." })
            .map(String.init)
        for part in parts {
            if let exact = exactTokenMap[part] {
                return exact
            }
            if let versioned = matchVersionedExecutable(part) {
                return versioned
            }
        }

        return nil
    }

    private static func matchVersionedExecutable(_ base: String) -> ProcessIconKind? {
        for (prefix, kind) in versionedPrefixes {
            guard base.hasPrefix(prefix), base.count > prefix.count else { continue }
            let suffix = base.dropFirst(prefix.count)
            let stripped = suffix.drop(while: { $0 == "-" || $0 == "@" || $0 == "_" })
            guard let first = stripped.first, first.isNumber else { continue }
            let validRest = stripped.allSatisfy { $0.isNumber || $0 == "." || $0 == "-" }
            if validRest {
                return kind
            }
        }
        return nil
    }

    // MARK: - Helpers

    private static func isNodeExecutable(_ base: String) -> Bool {
        if base == "node" || base == "nodejs" {
            return true
        }
        return matchVersionedExecutable(base) == .node
    }

    private static func isAppBundleExecutable(_ path: String?) -> Bool {
        guard let lower = path?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !lower.isEmpty else {
            return false
        }
        if lower.contains("python.framework/") {
            return false
        }
        return lower.contains(".app/contents/") || lower.hasSuffix(".app")
    }

    private static func commandPrimaryToken(_ command: String?) -> String? {
        guard let command else { return nil }
        let tokens = tokenize(command)
        var idx = 0
        while idx < tokens.count && isEnvAssignmentToken(tokens[idx]) {
            idx += 1
        }
        return idx < tokens.count ? tokens[idx] : nil
    }

    private static func skipLeadingAssignmentsAndShellBuiltins(_ tokens: [String]) -> Int {
        var idx = 0
        while idx < tokens.count {
            let tok = tokens[idx]
            let lower = tok.lowercased()
            if isEnvAssignmentToken(tok) {
                idx += 1
                continue
            }
            if lower == "export" {
                idx += 1
                continue
            }
            if lower == "cd" {
                // Skip `cd <dir>` in case a caller passed a segment without splitting or leading whitespace
                idx += min(2, tokens.count - idx)
                continue
            }
            break
        }
        return idx
    }

    private static func extractInlineShellScript(from args: [String]) -> String? {
        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "--" {
                return nil
            }
            if arg.hasPrefix("-") {
                if !arg.hasPrefix("--") && arg.dropFirst().contains("c") {
                    if i + 1 < args.count {
                        return args[i + 1]
                    }
                    return nil
                }
                i += 1
            } else {
                return nil
            }
        }
        return nil
    }

    private static func unwrapQuotedWholeCommand(_ trimmed: String) -> String {
        guard trimmed.count >= 2,
              let first = trimmed.first,
              (first == "\"" || first == "'"),
              trimmed.last == first else {
            return trimmed
        }
        let inner = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !inner.isEmpty, !inner.contains(first) else {
            return trimmed
        }
        return inner
    }

    private static func splitShellSegments(_ text: String) -> [String] {
        var segments: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false
        var iterator = text.makeIterator()

        while let ch = iterator.next() {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\", quote != "'" {
                current.append(ch)
                escaped = true
                continue
            }
            if let activeQuote = quote {
                if ch == activeQuote {
                    quote = nil
                }
                current.append(ch)
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                current.append(ch)
                continue
            }
            if ch == ";" || ch == "\n" || ch == "|" || ch == "&" {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    segments.append(trimmed)
                }
                current.removeAll(keepingCapacity: true)
                continue
            }
            current.append(ch)
        }

        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            segments.append(trimmed)
        }
        return segments
    }

    private static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false
        var hasToken = false

        for ch in text {
            if escaped {
                current.append(ch)
                escaped = false
                hasToken = true
                continue
            }
            if ch == "\\", quote != "'" {
                escaped = true
                hasToken = true
                continue
            }
            if let activeQuote = quote {
                if ch == activeQuote {
                    quote = nil
                } else {
                    current.append(ch)
                }
                hasToken = true
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                hasToken = true
                continue
            }
            if ch.isWhitespace {
                if hasToken {
                    tokens.append(current)
                    current.removeAll(keepingCapacity: true)
                    hasToken = false
                }
                continue
            }
            current.append(ch)
            hasToken = true
        }

        if hasToken {
            tokens.append(current)
        }
        return tokens
    }

    private static func isEnvAssignmentToken(_ token: String) -> Bool {
        guard let eqIndex = token.firstIndex(of: "="), eqIndex > token.startIndex else {
            return false
        }
        let key = token[..<eqIndex]
        return key.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    private static func basenameLowercased(_ token: String) -> String {
        URL(fileURLWithPath: token).lastPathComponent.lowercased()
    }
}
