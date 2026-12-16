import Foundation
import Testing
@testable import DevBarCore

@Test func processTreeResolverWalksUpChildWorkersToShellBoundary() {
    let zshShell = RawProcessInfo(
        pid: 4000,
        ppid: 3900,
        pgid: 4000,
        uid: 501,
        name: "zsh",
        executablePath: "/bin/zsh",
        workingDirectory: "/Users/dev/my-saas",
        commandLine: "-zsh"
    )
    let pnpmRoot = RawProcessInfo(
        pid: 4100,
        ppid: 4000,
        pgid: 4100,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/my-saas",
        commandLine: "pnpm run dev"
    )
    let nextParent = RawProcessInfo(
        pid: 4112,
        ppid: 4100,
        pgid: 4100,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/my-saas/apps/web",
        commandLine: "node /Users/dev/my-saas/node_modules/.bin/next dev"
    )
    let socketLeaf = RawProcessInfo(
        pid: 4129,
        ppid: 4112,
        pgid: 4100,
        uid: 501,
        name: "next-server",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/my-saas/apps/web",
        commandLine: "next-router-worker"
    )

    let table: [Int32: RawProcessInfo] = [
        4000: zshShell,
        4100: pnpmRoot,
        4112: nextParent,
        4129: socketLeaf
    ]

    let root = ProcessTreeResolver.resolveRoot(for: socketLeaf, selfPID: 9999) { pid in
        table[pid]
    }

    #expect(root.rootPID == 4100)
    #expect(root.rootPGID == 4100)
    #expect(root.command == "pnpm run dev")
    #expect(root.workingDirectory == "/Users/dev/my-saas")
}

@Test func portClassifierDistinguishesWorkspaceUnattachedDevAndSystemNoiseAndAppliesOverrides() {
    let worktree = WorktreeEntry(path: "/Users/dev/my-saas", branch: "feat/billing", isMainWorktree: true)
    let repo = WorkspaceRepo(rootPath: "/Users/dev/my-saas", worktrees: [worktree])
    let match = WorkspaceMatch(repo: repo, worktree: worktree)

    // 1. macOS ControlCenter on :5000 -> Tier 3 systemNoise
    let controlCenter = RawProcessInfo(
        pid: 620,
        ppid: 1,
        pgid: 620,
        uid: 501,
        name: "ControlCenter",
        executablePath: "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter",
        workingDirectory: "/",
        commandLine: "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter"
    )
    #expect(PortClassifier.classify(process: controlCenter, workspaceMatch: nil) == .systemNoise)

    // 2. Standalone redis-server on :6379 outside repo -> Tier 2 unattachedDev
    let redis = RawProcessInfo(
        pid: 1820,
        ppid: 1,
        pgid: 1820,
        uid: 501,
        name: "redis-server",
        executablePath: "/opt/homebrew/opt/redis/bin/redis-server",
        workingDirectory: "/opt/homebrew/var/db/redis",
        commandLine: "/opt/homebrew/opt/redis/bin/redis-server 127.0.0.1:6379"
    )
    #expect(PortClassifier.classify(process: redis, workspaceMatch: nil) == .unattachedDev)

    // 3. Workspace-owned server on :3000 with custom pinned restart command override
    let leaf = RawProcessInfo(
        pid: 4129,
        ppid: 4100,
        pgid: 4100,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/my-saas",
        commandLine: "next-server"
    )
    let root = ResolvedRootCommand(
        rootPID: 4100,
        rootPGID: 4100,
        command: "pnpm run dev",
        workingDirectory: "/Users/dev/my-saas"
    )
    var prefs = AppPreferences()
    prefs.setRestartCommand("pnpm --filter web dev", forWorkspace: "/Users/dev/my-saas")

    let built = PortClassifier.buildListeningPort(
        from: RawPortSample(port: 3000, process: leaf, cpuPercent: 2.5),
        root: root,
        workspaceMatch: match,
        preferences: prefs,
        currentUID: 501
    )

    #expect(built.tier == .workspaceOwned)
    #expect(built.workspaceID == worktree.id)
    #expect(built.repoID == repo.id)
    #expect(built.rootCommand == "pnpm --filter web dev")
    #expect(built.isRestartable)
}

@Test func portClassifierDetectsDockerComposeAndContainerRuntimeProxyPorts() {
    let composePort = ListeningPort(
        port: 5432,
        pid: 0,
        processName: "postgres",
        tier: .workspaceOwned,
        source: .composeService,
        composeProjectName: "my-saas",
        composeServiceName: "db"
    )
    #expect(PortClassifier.isDockerPort(composePort) == true)

    let dockerDesktopProxy = ListeningPort(
        port: 6379,
        pid: 901,
        processName: "com.docker.backend",
        executablePath: "/Applications/Docker.app/Contents/MacOS/com.docker.backend",
        tier: .systemNoise
    )
    #expect(PortClassifier.isDockerPort(dockerDesktopProxy) == true)

    let orbstackProxy = ListeningPort(
        port: 8080,
        pid: 902,
        processName: "OrbStack Helper",
        executablePath: "/Applications/OrbStack.app/Contents/Frameworks/OrbStack Helper.app/Contents/MacOS/OrbStack Helper",
        tier: .systemNoise
    )
    #expect(PortClassifier.isDockerPort(orbstackProxy) == true)

    let limaSSH = ListeningPort(
        port: 5433,
        pid: 903,
        processName: "ssh",
        rootCommand: "ssh -F /Users/dev/.lima/default/ssh.config -L 5433:127.0.0.1:5433 lima-default",
        tier: .systemNoise
    )
    #expect(PortClassifier.isDockerPort(limaSSH) == true)

    let hostNode = ListeningPort(
        port: 3000,
        pid: 1001,
        processName: "node",
        executablePath: "/opt/homebrew/bin/node",
        rootCommand: "pnpm dev",
        tier: .workspaceOwned
    )
    #expect(PortClassifier.isDockerPort(hostNode) == false)
}

@Test func processTreeResolverWalksPastIntermediateSubshellsForNpmPnpmYarnAndBun() {
    let interactiveShell = RawProcessInfo(
        pid: 4000,
        ppid: 3900,
        pgid: 4000,
        uid: 501,
        name: "zsh",
        executablePath: "/bin/zsh",
        workingDirectory: "/Users/dev/app",
        commandLine: "-zsh"
    )

    // 1. npm run dev -> sh -c "next dev" -> node .../next dev
    let npmParent = RawProcessInfo(
        pid: 4100,
        ppid: 4000,
        pgid: 4100,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/app",
        commandLine: "/opt/homebrew/bin/node /opt/homebrew/lib/node_modules/npm/bin/npm-cli.js run dev"
    )
    let npmSubshell = RawProcessInfo(
        pid: 4110,
        ppid: 4100,
        pgid: 4100,
        uid: 501,
        name: "sh",
        executablePath: "/bin/sh",
        workingDirectory: "/Users/dev/app",
        commandLine: "sh -c \"next dev\""
    )
    let npmLeaf = RawProcessInfo(
        pid: 4120,
        ppid: 4110,
        pgid: 4100,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/app",
        commandLine: "/opt/homebrew/bin/node /Users/dev/app/node_modules/.bin/next dev"
    )
    let npmTable: [Int32: RawProcessInfo] = [
        4000: interactiveShell,
        4100: npmParent,
        4110: npmSubshell,
        4120: npmLeaf
    ]
    let npmRoot = ProcessTreeResolver.resolveRoot(for: npmLeaf, selfPID: 9999) { npmTable[$0] }
    #expect(npmRoot.rootPID == 4100)
    #expect(npmRoot.command == "npm run dev")
    #expect(npmRoot.workingDirectory == "/Users/dev/app")

    // 2. yarn via node .../yarn.js -> sh -c -> vite
    let yarnParent = RawProcessInfo(
        pid: 4200,
        ppid: 4000,
        pgid: 4200,
        uid: 501,
        name: "node",
        executablePath: "/usr/local/bin/node",
        workingDirectory: "/Users/dev/app",
        commandLine: "/usr/local/bin/node /Users/dev/.corepack/yarn.js dev"
    )
    let yarnSubshell = RawProcessInfo(
        pid: 4210,
        ppid: 4200,
        pgid: 4200,
        uid: 501,
        name: "sh",
        executablePath: "/bin/sh",
        workingDirectory: "/Users/dev/app",
        commandLine: "/bin/sh -c \"vite --port 5173\""
    )
    let yarnLeaf = RawProcessInfo(
        pid: 4220,
        ppid: 4210,
        pgid: 4200,
        uid: 501,
        name: "node",
        executablePath: "/usr/local/bin/node",
        workingDirectory: "/Users/dev/app",
        commandLine: "node /Users/dev/app/node_modules/.bin/vite --port 5173"
    )
    let yarnTable: [Int32: RawProcessInfo] = [
        4000: interactiveShell,
        4200: yarnParent,
        4210: yarnSubshell,
        4220: yarnLeaf
    ]
    let yarnRoot = ProcessTreeResolver.resolveRoot(for: yarnLeaf, selfPID: 9999) { yarnTable[$0] }
    #expect(yarnRoot.rootPID == 4200)
    #expect(yarnRoot.command == "yarn dev")

    // 3. pnpm dev -> nested sh -c -> bash -c -> node
    let pnpmParent = RawProcessInfo(
        pid: 4300,
        ppid: 4000,
        pgid: 4300,
        uid: 501,
        name: "pnpm",
        executablePath: "/opt/homebrew/bin/pnpm",
        workingDirectory: "/Users/dev/app",
        commandLine: "pnpm dev"
    )
    let pnpmSh = RawProcessInfo(
        pid: 4310,
        ppid: 4300,
        pgid: 4300,
        uid: 501,
        name: "sh",
        executablePath: "/bin/sh",
        workingDirectory: "/Users/dev/app",
        commandLine: "sh -c \"bash -c 'astro dev'\""
    )
    let pnpmBash = RawProcessInfo(
        pid: 4315,
        ppid: 4310,
        pgid: 4300,
        uid: 501,
        name: "bash",
        executablePath: "/bin/bash",
        workingDirectory: "/Users/dev/app",
        commandLine: "bash -c \"astro dev\""
    )
    let pnpmLeaf = RawProcessInfo(
        pid: 4320,
        ppid: 4315,
        pgid: 4300,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/app",
        commandLine: "node /Users/dev/app/node_modules/.bin/astro dev"
    )
    let pnpmTable: [Int32: RawProcessInfo] = [
        4000: interactiveShell,
        4300: pnpmParent,
        4310: pnpmSh,
        4315: pnpmBash,
        4320: pnpmLeaf
    ]
    let pnpmRoot = ProcessTreeResolver.resolveRoot(for: pnpmLeaf, selfPID: 9999) { pnpmTable[$0] }
    #expect(pnpmRoot.rootPID == 4300)
    #expect(pnpmRoot.command == "pnpm dev")

    // 4. bun run dev -> sh -c -> bun server
    let bunParent = RawProcessInfo(
        pid: 4400,
        ppid: 4000,
        pgid: 4400,
        uid: 501,
        name: "bun",
        executablePath: "/opt/homebrew/bin/bun",
        workingDirectory: "/Users/dev/app",
        commandLine: "bun run dev"
    )
    let bunSubshell = RawProcessInfo(
        pid: 4410,
        ppid: 4400,
        pgid: 4400,
        uid: 501,
        name: "sh",
        executablePath: "/bin/sh",
        workingDirectory: "/Users/dev/app",
        commandLine: "sh -c \"bun --hot src/index.ts\""
    )
    let bunLeaf = RawProcessInfo(
        pid: 4420,
        ppid: 4410,
        pgid: 4400,
        uid: 501,
        name: "bun",
        executablePath: "/opt/homebrew/bin/bun",
        workingDirectory: "/Users/dev/app",
        commandLine: "bun --hot src/index.ts"
    )
    let bunTable: [Int32: RawProcessInfo] = [
        4000: interactiveShell,
        4400: bunParent,
        4410: bunSubshell,
        4420: bunLeaf
    ]
    let bunRoot = ProcessTreeResolver.resolveRoot(for: bunLeaf, selfPID: 9999) { bunTable[$0] }
    #expect(bunRoot.rootPID == 4400)
    #expect(bunRoot.command == "bun run dev")
}

@Test func processTreeResolverStopsAtInteractiveAndBoundaryLaunchedShells() {
    // 1. Boundary-launched: DevBarApp -> /bin/zsh -lc "pnpm dev" -> pnpm dev -> sh -c -> node
    let devBarApp = RawProcessInfo(
        pid: 3000,
        ppid: 1,
        pgid: 3000,
        uid: 501,
        name: "DevBarApp",
        executablePath: "/Applications/DevBar.app/Contents/MacOS/DevBarApp",
        workingDirectory: "/",
        commandLine: "/Applications/DevBar.app/Contents/MacOS/DevBarApp"
    )
    let boundaryShell = RawProcessInfo(
        pid: 4000,
        ppid: 3000,
        pgid: 4000,
        uid: 501,
        name: "zsh",
        executablePath: "/bin/zsh",
        workingDirectory: "/Users/dev/my-saas",
        commandLine: "/bin/zsh -lc \"pnpm dev\""
    )
    let pnpmRoot = RawProcessInfo(
        pid: 4100,
        ppid: 4000,
        pgid: 4000,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/my-saas",
        commandLine: "pnpm dev"
    )
    let subshell = RawProcessInfo(
        pid: 4110,
        ppid: 4100,
        pgid: 4000,
        uid: 501,
        name: "sh",
        executablePath: "/bin/sh",
        workingDirectory: "/Users/dev/my-saas",
        commandLine: "sh -c \"next dev\""
    )
    let leaf = RawProcessInfo(
        pid: 4120,
        ppid: 4110,
        pgid: 4000,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/my-saas",
        commandLine: "node /Users/dev/my-saas/node_modules/.bin/next dev"
    )
    let boundaryTable: [Int32: RawProcessInfo] = [
        3000: devBarApp,
        4000: boundaryShell,
        4100: pnpmRoot,
        4110: subshell,
        4120: leaf
    ]
    let resolvedFromBoundary = ProcessTreeResolver.resolveRoot(for: leaf, selfPID: 9999) {
        boundaryTable[$0]
    }
    #expect(resolvedFromBoundary.rootPID == 4100)
    #expect(resolvedFromBoundary.command == "pnpm dev")
    #expect(resolvedFromBoundary.workingDirectory == "/Users/dev/my-saas")

    // 2. Interactive -zsh spawning plain node server.js directly -> stops below -zsh and preserves node command
    let interactiveShell = RawProcessInfo(
        pid: 5000,
        ppid: 4900,
        pgid: 5000,
        uid: 501,
        name: "zsh",
        executablePath: "/bin/zsh",
        workingDirectory: "/Users/dev/api",
        commandLine: "-zsh"
    )
    let plainNode = RawProcessInfo(
        pid: 5100,
        ppid: 5000,
        pgid: 5100,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/api",
        commandLine: "node server.js --port 3000"
    )
    let plainTable: [Int32: RawProcessInfo] = [
        5000: interactiveShell,
        5100: plainNode
    ]
    let resolvedPlain = ProcessTreeResolver.resolveRoot(for: plainNode, selfPID: 9999) {
        plainTable[$0]
    }
    #expect(resolvedPlain.rootPID == 5100)
    #expect(resolvedPlain.command == "node server.js --port 3000")
    #expect(resolvedPlain.workingDirectory == "/Users/dev/api")
}

@Test func processTreeResolverNormalizesNodeWrappedPackageManagerCommands() {
    #expect(
        ProcessTreeResolver.normalizeRunnerCommand(
            "/opt/homebrew/bin/node /opt/homebrew/lib/node_modules/npm/bin/npm-cli.js run dev"
        ) == "npm run dev"
    )
    #expect(
        ProcessTreeResolver.normalizeRunnerCommand(
            "/usr/local/bin/node /Users/dev/.corepack/yarn.js dev"
        ) == "yarn dev"
    )
    #expect(
        ProcessTreeResolver.normalizeRunnerCommand(
            "/usr/local/bin/node /Users/dev/.corepack/yarn.cjs start --port 4000"
        ) == "yarn start --port 4000"
    )
    #expect(
        ProcessTreeResolver.normalizeRunnerCommand(
            "/opt/homebrew/bin/node /opt/homebrew/lib/node_modules/pnpm/bin/pnpm.cjs --filter web dev"
        ) == "pnpm --filter web dev"
    )
    #expect(
        ProcessTreeResolver.normalizeRunnerCommand(
            "/opt/homebrew/bin/node /opt/homebrew/lib/node_modules/npm/bin/npx-cli.js next dev"
        ) == "npx next dev"
    )
    #expect(
        ProcessTreeResolver.normalizeRunnerCommand(
            "\"/Users/my user/bin/node\" \"/Users/my user/npm-cli.js\" run dev"
        ) == "npm run dev"
    )
    #expect(
        ProcessTreeResolver.normalizeRunnerCommand(
            "node server.js --port 3000"
        ) == "node server.js --port 3000"
    )
}

@Test func processTreeResolverUsesRunnerEnvironmentFallbackAndRespectsPrecedence() {
    // 1. Detached / reparented child retains npm_* environment -> reconstructs command & package directory
    let detachedLeaf = RawProcessInfo(
        pid: 6100,
        ppid: 1,
        pgid: 6100,
        uid: 501,
        name: "next-server",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/app/apps/web",
        commandLine: "next-server (v15.0.0)",
        runnerEnvironment: RunnerEnvironment(
            lifecycleEvent: "dev",
            userAgent: "pnpm/9.12.0 npm/? node/v22.11.0 darwin arm64",
            execPath: "/opt/homebrew/lib/node_modules/pnpm/bin/pnpm.cjs",
            packageJSONPath: "/Users/dev/app/package.json"
        )
    )
    let fallbackRoot = ProcessTreeResolver.resolveRoot(for: detachedLeaf, selfPID: 9999) { _ in nil }
    #expect(fallbackRoot.rootPID == 6100)
    #expect(fallbackRoot.command == "pnpm run dev")
    #expect(fallbackRoot.workingDirectory == "/Users/dev/app")

    // Bun via npm_execpath without user agent
    let bunEnvLeaf = RawProcessInfo(
        pid: 6101,
        ppid: 1,
        pgid: 6101,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/bun-app",
        commandLine: "node dist/server.js",
        runnerEnvironment: RunnerEnvironment(
            lifecycleEvent: "start",
            userAgent: nil,
            execPath: "/opt/homebrew/bin/bun",
            packageJSONPath: "/Users/dev/bun-app/package.json"
        )
    )
    let bunFallback = ProcessTreeResolver.resolveRoot(for: bunEnvLeaf, selfPID: 9999) { _ in nil }
    #expect(bunFallback.command == "bun run start")
    #expect(bunFallback.workingDirectory == "/Users/dev/bun-app")

    // 2. Live ancestor command takes precedence over RunnerEnvironment fallback
    let interactiveShell = RawProcessInfo(
        pid: 7000,
        ppid: 6900,
        pgid: 7000,
        uid: 501,
        name: "zsh",
        executablePath: "/bin/zsh",
        workingDirectory: "/Users/dev/monorepo",
        commandLine: "-zsh"
    )
    let livePnpm = RawProcessInfo(
        pid: 7100,
        ppid: 7000,
        pgid: 7100,
        uid: 501,
        name: "pnpm",
        executablePath: "/opt/homebrew/bin/pnpm",
        workingDirectory: "/Users/dev/monorepo",
        commandLine: "pnpm --filter web dev"
    )
    let subshell = RawProcessInfo(
        pid: 7110,
        ppid: 7100,
        pgid: 7100,
        uid: 501,
        name: "sh",
        executablePath: "/bin/sh",
        workingDirectory: "/Users/dev/monorepo/apps/web",
        commandLine: "sh -c \"next dev\""
    )
    let webLeaf = RawProcessInfo(
        pid: 7120,
        ppid: 7110,
        pgid: 7100,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/monorepo/apps/web",
        commandLine: "next-router-worker",
        runnerEnvironment: RunnerEnvironment(
            lifecycleEvent: "dev",
            userAgent: "pnpm/9.12.0 npm/? node/v22.11.0 darwin arm64",
            execPath: "/opt/homebrew/lib/node_modules/pnpm/bin/pnpm.cjs",
            packageJSONPath: "/Users/dev/monorepo/apps/web/package.json"
        )
    )
    let liveTable: [Int32: RawProcessInfo] = [
        7000: interactiveShell,
        7100: livePnpm,
        7110: subshell,
        7120: webLeaf
    ]
    let liveRoot = ProcessTreeResolver.resolveRoot(for: webLeaf, selfPID: 9999) { liveTable[$0] }
    #expect(liveRoot.rootPID == 7100)
    #expect(liveRoot.command == "pnpm --filter web dev")
    #expect(liveRoot.workingDirectory == "/Users/dev/monorepo")

    // 3. Workspace restart-command override takes highest precedence over both live root and fallback
    let worktree = WorktreeEntry(path: "/Users/dev/monorepo", branch: "main", isMainWorktree: true)
    let repo = WorkspaceRepo(rootPath: "/Users/dev/monorepo", worktrees: [worktree])
    let match = WorkspaceMatch(repo: repo, worktree: worktree)
    var prefs = AppPreferences()
    prefs.setRestartCommand("pnpm --filter web dev --port 3001", forWorkspace: "/Users/dev/monorepo")

    let built = PortClassifier.buildListeningPort(
        from: RawPortSample(port: 3000, process: webLeaf, cpuPercent: 1.0),
        root: liveRoot,
        workspaceMatch: match,
        preferences: prefs,
        currentUID: 501
    )
    #expect(built.rootCommand == "pnpm --filter web dev --port 3001")
    #expect(built.rootWorkingDirectory == "/Users/dev/monorepo")
}

@Test func portProbeExtractsNpmRunnerEnvironmentFromProcArgs2() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-runner-env-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let packageJSON = tempDir.appendingPathComponent("package.json")
    try "{}".write(to: packageJSON, atomically: true, encoding: .utf8)

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = ["-u", "-c", "import time; print('READY', flush=True); time.sleep(30)"]
    process.currentDirectoryURL = tempDir
    var env = ProcessInfo.processInfo.environment
    env["npm_lifecycle_event"] = "dev"
    env["npm_config_user_agent"] = "pnpm/9.12.0 npm/? node/v22.11.0 darwin arm64"
    env["npm_execpath"] = "/opt/homebrew/lib/node_modules/pnpm/bin/pnpm.cjs"
    env["npm_package_json"] = packageJSON.path
    process.environment = env

    let outPipe = Pipe()
    process.standardOutput = outPipe
    process.standardError = Pipe()
    try process.run()
    defer {
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
    }

    var ready = ""
    while !ready.contains("\n") {
        let chunk = outPipe.fileHandleForReading.availableData
        if chunk.isEmpty { break }
        ready += String(data: chunk, encoding: .utf8) ?? ""
    }

    let info = try #require(PortProbe.readProcessInfo(pid: process.processIdentifier))
    let runnerEnv = try #require(info.runnerEnvironment)
    #expect(runnerEnv.lifecycleEvent == "dev")
    #expect(runnerEnv.userAgent == "pnpm/9.12.0 npm/? node/v22.11.0 darwin arm64")
    #expect(runnerEnv.execPath == "/opt/homebrew/lib/node_modules/pnpm/bin/pnpm.cjs")
    #expect(runnerEnv.packageJSONPath == CanonicalPath.resolve(packageJSON.path))
}

@Test func processTreeResolverStopsAtMprocsBoundaryAndIgnoresNpxLifecycleSentinel() {
    let zshShell = RawProcessInfo(
        pid: 62738,
        ppid: 62737,
        pgid: 62738,
        uid: 501,
        name: "zsh",
        executablePath: "/bin/zsh",
        workingDirectory: "/Users/dev/acb-rest-api",
        commandLine: "-zsh"
    )
    let mprocs = RawProcessInfo(
        pid: 63355,
        ppid: 62738,
        pgid: 63355,
        uid: 501,
        name: "mprocs",
        executablePath: "/opt/homebrew/bin/mprocs",
        workingDirectory: "/Users/dev/acb-rest-api",
        commandLine: "mprocs"
    )
    let nodemon = RawProcessInfo(
        pid: 63358,
        ppid: 63355,
        pgid: 63358,
        uid: 501,
        name: "node",
        executablePath: "/Users/dev/.nvm/versions/node/v18.20.8/bin/node",
        workingDirectory: "/Users/dev/acb-rest-api",
        commandLine: "node /Users/dev/acb-rest-api/node_modules/.bin/nodemon -- ./index.js"
    )
    let npmExec = RawProcessInfo(
        pid: 63418,
        ppid: 63358,
        pgid: 63358,
        uid: 501,
        name: "npm exec @babel/node ./index.js",
        executablePath: "/Users/dev/.nvm/versions/node/v18.20.8/bin/node",
        workingDirectory: "/Users/dev/acb-rest-api",
        commandLine: "npm exec @babel/node ./index.js"
    )
    let babelNode = RawProcessInfo(
        pid: 63460,
        ppid: 63418,
        pgid: 63358,
        uid: 501,
        name: "node",
        executablePath: "/Users/dev/.nvm/versions/node/v18.20.8/bin/node",
        workingDirectory: "/Users/dev/acb-rest-api",
        commandLine: "node /Users/dev/acb-rest-api/node_modules/.bin/babel-node ./index.js"
    )
    let leaf = RawProcessInfo(
        pid: 63464,
        ppid: 63460,
        pgid: 63358,
        uid: 501,
        name: "node",
        executablePath: "/Users/dev/.nvm/versions/node/v18.20.8/bin/node",
        workingDirectory: "/Users/dev/acb-rest-api",
        commandLine: "/Users/dev/.nvm/versions/node/v18.20.8/bin/node /Users/dev/acb-rest-api/node_modules/@babel/node/lib/_babel-node ./index.js",
        runnerEnvironment: RunnerEnvironment(
            lifecycleEvent: "npx",
            userAgent: "npm/10.8.2",
            execPath: "/Users/dev/.nvm/versions/node/v18.20.8/lib/node_modules/npm/bin/npm-cli.js",
            packageJSONPath: "/Users/dev/acb-rest-api/package.json"
        )
    )

    let table: [Int32: RawProcessInfo] = [
        62738: zshShell,
        63355: mprocs,
        63358: nodemon,
        63418: npmExec,
        63460: babelNode,
        63464: leaf
    ]

    let resolved = ProcessTreeResolver.resolveRoot(for: leaf, selfPID: 9999) {
        table[$0]
    }
    #expect(resolved.rootPID == 63358)
    #expect(resolved.command == "node /Users/dev/acb-rest-api/node_modules/.bin/nodemon -- ./index.js")
    #expect(resolved.workingDirectory == "/Users/dev/acb-rest-api")
}

@Test func processTreeResolverDoesNotSynthesizeNpmRunNpxFromNpxLifecycleSentinel() {
    let detachedLeaf = RawProcessInfo(
        pid: 9100,
        ppid: 1,
        pgid: 9100,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/api",
        commandLine: "node /Users/dev/api/node_modules/@babel/node/lib/_babel-node ./index.js",
        runnerEnvironment: RunnerEnvironment(
            lifecycleEvent: "npx",
            userAgent: "npm/10.8.2",
            execPath: "/opt/homebrew/lib/node_modules/npm/bin/npm-cli.js",
            packageJSONPath: "/Users/dev/api/package.json"
        )
    )

    let resolved = ProcessTreeResolver.resolveRoot(for: detachedLeaf, selfPID: 9999) { _ in nil }
    #expect(resolved.rootPID == 9100)
    #expect(resolved.command == "node /Users/dev/api/node_modules/@babel/node/lib/_babel-node ./index.js")
}

@Test func portClassifierMapsListeningPortsAndProcessesToRuntimeTabs() {
    let worktree = WorktreeEntry(path: "/Users/dev/web-app", branch: "main", isMainWorktree: true)
    let repo = WorkspaceRepo(rootPath: "/Users/dev/web-app", worktrees: [worktree])
    let match = WorkspaceMatch(repo: repo, worktree: worktree)

    // ListeningPort classification
    let workspacePort = ListeningPort(
        port: 3000,
        pid: 1001,
        processName: "node",
        tier: .workspaceOwned,
        workspaceID: worktree.id,
        repoID: repo.id
    )
    #expect(PortClassifier.tab(for: workspacePort) == .dev)

    let unattachedDevPort = ListeningPort(
        port: 3001,
        pid: 1002,
        processName: "vite",
        tier: .unattachedDev
    )
    #expect(PortClassifier.tab(for: unattachedDevPort) == .dev)

    let hostDBPort = ListeningPort(
        port: 6379,
        pid: 1012,
        processName: "redis-server",
        executablePath: "/opt/homebrew/opt/redis/bin/redis-server",
        tier: .unattachedDev
    )
    #expect(PortClassifier.tab(for: hostDBPort) == .databases)

    let composeDBPort = ListeningPort(
        port: 5432,
        pid: 0,
        processName: "postgres",
        tier: .workspaceOwned,
        source: .composeService,
        composeProjectName: "infra",
        composeServiceName: "db",
        containerImageName: "postgres:16-alpine"
    )
    #expect(PortClassifier.tab(for: composeDBPort) == .databases)

    let composeWebPort = ListeningPort(
        port: 8080,
        pid: 0,
        processName: "nginx (compose)",
        tier: .workspaceOwned,
        source: .composeService,
        composeProjectName: "infra",
        composeServiceName: "nginx",
        containerImageName: "nginx:alpine"
    )
    #expect(PortClassifier.tab(for: composeWebPort) == .docker)

    let dockerProxyPort = ListeningPort(
        port: 8080,
        pid: 1003,
        processName: "com.docker.backend",
        executablePath: "/Applications/Docker.app/Contents/MacOS/com.docker.backend",
        tier: .systemNoise
    )
    #expect(PortClassifier.tab(for: dockerProxyPort) == .docker)

    let otherAppPort = ListeningPort(
        port: 5000,
        pid: 1004,
        processName: "ControlCenter",
        executablePath: "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter",
        tier: .systemNoise
    )
    #expect(PortClassifier.tab(for: otherAppPort) == .other)

    let figmaPort = ListeningPort(
        port: 44950,
        pid: 1005,
        processName: "Figma",
        executablePath: "/Applications/Figma.app/Contents/MacOS/Figma",
        tier: .systemNoise
    )
    #expect(PortClassifier.tab(for: figmaPort) == .other)

    // SystemProcess classification
    let nodeProc = SystemProcess(
        pid: 2001,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        listeningPorts: [3000]
    )
    #expect(PortClassifier.tab(for: nodeProc, hostPortsByPID: [:], workspaceMatch: nil) == .dev)

    let customBinaryInWorkspace = SystemProcess(
        pid: 2002,
        name: "my-custom-server",
        workingDirectory: "/Users/dev/web-app",
        listeningPorts: [4000]
    )
    #expect(PortClassifier.tab(for: customBinaryInWorkspace, hostPortsByPID: [:], workspaceMatch: match) == .dev)

    let supervisedProc = SystemProcess(
        pid: 2003,
        name: "custom-supervised",
        isSupervised: true
    )
    #expect(PortClassifier.tab(for: supervisedProc, hostPortsByPID: [:], workspaceMatch: nil) == .dev)

    let dockerProcByPort = SystemProcess(
        pid: 1003,
        name: "proxy-worker",
        listeningPorts: [8080]
    )
    #expect(
        PortClassifier.tab(
            for: dockerProcByPort,
            hostPortsByPID: [1003: [dockerProxyPort]],
            workspaceMatch: nil
        ) == .docker
    )

    let orbstackProc = SystemProcess(
        pid: 2004,
        name: "OrbStack Helper",
        executablePath: "/Applications/OrbStack.app/Contents/Frameworks/OrbStack Helper.app/Contents/MacOS/OrbStack Helper",
        listeningPorts: [9000]
    )
    #expect(PortClassifier.tab(for: orbstackProc, hostPortsByPID: [:], workspaceMatch: nil) == .docker)

    let spotifyProc = SystemProcess(
        pid: 2005,
        name: "Spotify",
        executablePath: "/Applications/Spotify.app/Contents/MacOS/Spotify",
        listeningPorts: [57621]
    )
    #expect(PortClassifier.tab(for: spotifyProc, hostPortsByPID: [:], workspaceMatch: nil) == .other)
}

@Test func portClassifierRoutesHostDBsDockerDBsAndWorkspaceShellScriptsToExpectedTabs() {
    // 1. Host DB binaries (including leaf executablePath under a .sh wrapper) -> .databases
    for (name, execPath) in [
        ("postgres", "/opt/homebrew/opt/postgresql@16/bin/postgres"),
        ("mysqld", "/opt/homebrew/bin/mysqld"),
        ("mariadbd", "/opt/homebrew/bin/mariadbd"),
        ("redis-server", "/opt/homebrew/bin/redis-server"),
        ("valkey-server", "/opt/homebrew/bin/valkey-server"),
        ("mongod", "/opt/homebrew/bin/mongod"),
        ("clickhouse", "/opt/homebrew/bin/clickhouse-server"),
        ("minio", "/opt/homebrew/bin/minio")
    ] {
        let port = ListeningPort(
            port: 9000,
            pid: 5001,
            processName: name,
            executablePath: execPath,
            tier: .unattachedDev
        )
        #expect(PortClassifier.tab(for: port) == .databases)
    }

    let scriptLeafMinio = RawProcessInfo(
        pid: 5101,
        ppid: 5100,
        pgid: 5100,
        uid: 501,
        name: "minio",
        executablePath: "/opt/homebrew/bin/minio",
        workingDirectory: "/Users/dev/my-app/local-minio",
        commandLine: "minio server ./data"
    )
    let scriptRoot = ResolvedRootCommand(
        rootPID: 5100,
        rootPGID: 5100,
        command: "/bin/sh ./local-minio/start-minio.sh",
        workingDirectory: "/Users/dev/my-app",
        rootProcessName: "start-minio.sh"
    )
    let builtMinio = PortClassifier.buildListeningPort(
        from: RawPortSample(port: 9000, process: scriptLeafMinio),
        root: scriptRoot,
        workspaceMatch: nil,
        preferences: AppPreferences(),
        currentUID: 501
    )
    #expect(PortClassifier.tab(for: builtMinio) == .databases)

    // 2. Docker DB containers (by serviceName, imageName, or unambiguous DB port) -> .databases
    let genericServiceByImage = ListeningPort(
        id: "compose:9000:c-minio",
        port: 9000,
        pid: 0,
        processName: "storage (compose)",
        tier: .unattachedDev,
        source: .composeService,
        composeProjectName: "app",
        composeServiceName: "storage",
        containerImageName: "minio/minio:latest"
    )
    #expect(PortClassifier.tab(for: genericServiceByImage) == .databases)

    let genericServiceByPort = ListeningPort(
        id: "compose:5432:c-primary",
        port: 5432,
        pid: 0,
        processName: "primary (container)",
        tier: .unattachedDev,
        source: .composeService,
        composeServiceName: "primary",
        containerImageName: "custom/internal-base:1.0"
    )
    #expect(PortClassifier.tab(for: genericServiceByPort) == .databases)
    #expect(PortClassifier.isDatabaseContainer(serviceName: "primary", imageName: "minio/minio", publishedPorts: []))
    #expect(PortClassifier.isDatabaseContainer(serviceName: "redis", imageName: nil, publishedPorts: []))
    #expect(!PortClassifier.isDatabaseContainer(serviceName: "pgadmin", imageName: "dpage/pgadmin4", publishedPorts: [5050]))
    #expect(!PortClassifier.isDatabaseContainer(serviceName: "nginx", imageName: "nginx:alpine", publishedPorts: [8080]))

    // 3. Container runtime proxies stay in .docker even on DB-like ports (e.g. 6379, 9000)
    let orbProxyOn9000 = ListeningPort(
        port: 9000,
        pid: 902,
        processName: "OrbStack Helper",
        executablePath: "/Applications/OrbStack.app/Contents/Frameworks/OrbStack Helper.app/Contents/MacOS/OrbStack Helper",
        tier: .systemNoise
    )
    #expect(PortClassifier.tab(for: orbProxyOn9000) == .docker)

    // 4. Non-DB custom binary launched via workspace .sh script in non-Git project folder -> .dev
    let customLeaf = RawProcessInfo(
        pid: 6101,
        ppid: 6100,
        pgid: 6100,
        uid: 501,
        name: "rest-api",
        executablePath: "/Users/dev/my-app/bin/rest-api",
        workingDirectory: "/Users/dev/my-app",
        commandLine: "./bin/rest-api"
    )
    let customRoot = ResolvedRootCommand(
        rootPID: 6100,
        rootPGID: 6100,
        command: "/bin/bash ./run-local.sh rest-api",
        workingDirectory: "/Users/dev/my-app",
        rootProcessName: "run-local.sh rest-api"
    )
    let builtCustomAPI = PortClassifier.buildListeningPort(
        from: RawPortSample(port: 8080, process: customLeaf),
        root: customRoot,
        workspaceMatch: nil,
        preferences: AppPreferences(),
        currentUID: 501
    )
    #expect(builtCustomAPI.tier == .unattachedDev)
    #expect(builtCustomAPI.isRestartable)
    #expect(PortClassifier.tab(for: builtCustomAPI) == .dev)

    // Same script inside excluded system folder does not promote to .dev
    let systemRoot = ResolvedRootCommand(
        rootPID: 6200,
        rootPGID: 6200,
        command: "/bin/sh ./helper.sh",
        workingDirectory: "/Library/Application Support/Vendor",
        rootProcessName: "helper.sh"
    )
    let builtSystem = PortClassifier.buildListeningPort(
        from: RawPortSample(port: 8081, process: customLeaf),
        root: systemRoot,
        workspaceMatch: nil,
        preferences: AppPreferences(),
        currentUID: 501
    )
    #expect(builtSystem.tier == .systemNoise)
    #expect(PortClassifier.tab(for: builtSystem) == .other)
}

@Test func processTreeResolverResolvesParentDisplayNameAndHandlesQuotedProctitleAndIDEHelperBoundary() {
    // 1. IDE helper (.app/Contents/MacOS/Code Helper (Plugin)) acts as hard boundary
    let codeHelper = RawProcessInfo(
        pid: 3000,
        ppid: 1,
        pgid: 3000,
        uid: 501,
        name: "Code Helper (Plugin)",
        executablePath: "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)",
        workingDirectory: "/",
        commandLine: "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)"
    )
    let taskShell = RawProcessInfo(
        pid: 3100,
        ppid: 3000,
        pgid: 3100,
        uid: 501,
        name: "zsh",
        executablePath: "/bin/zsh",
        workingDirectory: "/Users/dev/my-app",
        commandLine: "/bin/zsh -c \"npm run start:dev\""
    )
    let npmParent = RawProcessInfo(
        pid: 3200,
        ppid: 3100,
        pgid: 3100,
        uid: 501,
        name: "npm run start:de", // macOS comm truncation
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/my-app",
        commandLine: "\"npm run start:dev\"" // legacy quoted proctitle defensively normalized
    )
    let nodeLeaf = RawProcessInfo(
        pid: 3210,
        ppid: 3200,
        pgid: 3100,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/my-app",
        commandLine: "node server.js"
    )
    let table: [Int32: RawProcessInfo] = [
        3000: codeHelper,
        3100: taskShell,
        3200: npmParent,
        3210: nodeLeaf
    ]
    let resolved = ProcessTreeResolver.resolveRoot(for: nodeLeaf, selfPID: 9999) { table[$0] }
    #expect(resolved.rootPID == 3200)
    #expect(resolved.command == "npm run start:dev")
    #expect(resolved.rootProcessName == "npm run start:dev")

    let portModel = PortClassifier.buildListeningPort(
        from: RawPortSample(port: 3000, process: nodeLeaf, cpuPercent: 1.5),
        root: resolved,
        workspaceMatch: nil,
        preferences: AppPreferences(),
        currentUID: 501
    )
    #expect(portModel.processName == "npm run start:dev")
    #expect(portModel.rootCommand == "npm run start:dev")
    #expect(portModel.rootPID == 3200)
    #expect(portModel.tier == .unattachedDev)

    // 2. Bare "npm" parent falls back to RunnerEnvironment lifecycle event
    let bareNpm = RawProcessInfo(
        pid: 4100,
        ppid: 1,
        pgid: 4100,
        uid: 501,
        name: "npm",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/my-app",
        commandLine: "npm"
    )
    let childWithEnv = RawProcessInfo(
        pid: 4110,
        ppid: 4100,
        pgid: 4100,
        uid: 501,
        name: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/my-app",
        commandLine: "node server.js",
        runnerEnvironment: RunnerEnvironment(
            lifecycleEvent: "dev",
            execPath: "/opt/homebrew/lib/node_modules/npm/bin/npm-cli.js",
            packageJSONPath: "/Users/dev/my-app/package.json"
        )
    )
    let bareTable: [Int32: RawProcessInfo] = [4100: bareNpm, 4110: childWithEnv]
    let bareResolved = ProcessTreeResolver.resolveRoot(for: childWithEnv, selfPID: 9999) { bareTable[$0] }
    #expect(bareResolved.rootPID == 4100)
    #expect(bareResolved.command == "npm run dev")
    #expect(bareResolved.rootProcessName == "npm run dev")

    // 3. displayName(forCommand:) strips leading env assignments and trailing flags
    #expect(ProcessTreeResolver.displayName(forCommand: "PORT=3000 npm run dev -- --port 3000") == "npm run dev")
    #expect(ProcessTreeResolver.displayName(forCommand: "pnpm --filter web dev") == "pnpm --filter web dev")
    #expect(ProcessTreeResolver.displayName(forCommand: "yarn workspace api start") == "yarn workspace api start")
}

@Test func portProbeReadsRealNpmRunCommandLineUnquotedAndResolvesParentScript() async throws {
    let npmCandidates = ["/opt/homebrew/bin/npm", "/usr/local/bin/npm"]
    guard let npmPath = npmCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
        return
    }

    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-real-npm-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    try """
    {
      "name": "devbar-test-npm",
      "scripts": {
        "dev": "node server.js"
      }
    }
    """.write(to: tempDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)

    try """
    const http = require('http');
    const server = http.createServer((req, res) => res.end('ok'));
    server.listen(0, '127.0.0.1', () => {
      console.log('PORT=' + server.address().port);
    });
    """.write(to: tempDir.appendingPathComponent("server.js"), atomically: true, encoding: .utf8)

    let process = Process()
    process.executableURL = URL(fileURLWithPath: npmPath)
    process.arguments = ["run", "dev"]
    process.currentDirectoryURL = tempDir
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
    process.environment = env
    let outPipe = Pipe()
    process.standardOutput = outPipe
    process.standardError = Pipe()
    try process.run()
    defer {
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
    }

    // Read until PORT=<num> is printed
    var boundPort: UInt16?
    var output = ""
    let readHandle = outPipe.fileHandleForReading
    for _ in 0..<80 {
        let fd = readHandle.fileDescriptor
        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        if poll(&pfd, 1, 50) > 0 {
            var buf = [UInt8](repeating: 0, count: 4096)
            let n = Darwin.read(fd, &buf, buf.count)
            if n > 0, let chunk = String(bytes: buf.prefix(n), encoding: .utf8) {
                output += chunk
                for line in output.components(separatedBy: .newlines) where line.hasPrefix("PORT=") {
                    boundPort = UInt16(line.dropFirst("PORT=".count).trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
        if boundPort != nil { break }
    }

    let portNum = try #require(boundPort)
    let probe = PortProbe()
    var sample: RawPortSample?
    for _ in 0..<40 {
        if let found = probe.scanListeners().first(where: { $0.port == portNum }) {
            sample = found
            break
        }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    let listener = try #require(sample)
    let npmInfo = try #require(PortProbe.readProcessInfo(pid: process.processIdentifier))
    #expect(npmInfo.commandLine == "npm run dev")

    let root = ProcessTreeResolver.resolveRoot(for: listener.process) { pid in
        probe.inspectProcess(pid: pid)
    }
    #expect(root.rootPID == process.processIdentifier)
    #expect(root.command == "npm run dev")
    #expect(root.rootProcessName == "npm run dev")
    #expect(root.workingDirectory == CanonicalPath.resolve(tempDir.path))

    let built = PortClassifier.buildListeningPort(
        from: listener,
        root: root,
        workspaceMatch: nil,
        preferences: AppPreferences()
    )
    #expect(built.processName == "npm run dev")
    #expect(built.rootCommand == "npm run dev")
    #expect(built.rootPID == process.processIdentifier)
}

@Test func processTreeResolverAndPortClassifierPreserveGitSubfolderCwdAndVersionedNvmNpmPath() {
    let repoWorktree = WorktreeEntry(path: "/Users/user/Work/mentor-dmg", branch: "main", isMainWorktree: true)
    let repo = WorkspaceRepo(rootPath: "/Users/user/Work/mentor-dmg", worktrees: [repoWorktree])
    let match = WorkspaceMatch(repo: repo, worktree: repoWorktree)

    // Case 1: npm launched inside subfolder `Work/mentor-dmg/admin` under nvm Node v16.20.2
    // (npm overwrites process.title/argv[0] to `"npm run start"`)
    let npmParent = RawProcessInfo(
        pid: 8100,
        ppid: 1,
        pgid: 8100,
        uid: 501,
        name: "npm run start",
        executablePath: "/Users/user/.nvm/versions/node/v16.20.2/bin/node",
        workingDirectory: "/Users/user/Work/mentor-dmg/admin",
        commandLine: "npm run start"
    )
    let nodeChild = RawProcessInfo(
        pid: 8120,
        ppid: 8100,
        pgid: 8100,
        uid: 501,
        name: "node",
        executablePath: "/Users/user/.nvm/versions/node/v16.20.2/bin/node",
        workingDirectory: "/Users/user/Work/mentor-dmg/admin",
        commandLine: "node scripts/start.js",
        runnerEnvironment: RunnerEnvironment(
            lifecycleEvent: "start",
            userAgent: "npm/8.19.4 node/v16.20.2 darwin arm64",
            execPath: "/Users/user/.nvm/versions/node/v16.20.2/lib/node_modules/npm/bin/npm-cli.js",
            packageJSONPath: "/Users/user/Work/mentor-dmg/admin/package.json"
        )
    )
    let table1: [Int32: RawProcessInfo] = [8100: npmParent, 8120: nodeChild]
    let root1 = ProcessTreeResolver.resolveRoot(
        for: nodeChild,
        selfPID: 9999,
        isExecutableFile: { $0 == "/Users/user/.nvm/versions/node/v16.20.2/bin/npm" }
    ) { table1[$0] }

    #expect(root1.rootPID == 8100)
    #expect(root1.workingDirectory == "/Users/user/Work/mentor-dmg/admin")
    #expect(root1.command == "/Users/user/.nvm/versions/node/v16.20.2/bin/npm run start")
    #expect(root1.rootProcessName == "npm run start")

    let built1 = PortClassifier.buildListeningPort(
        from: RawPortSample(port: 3000, process: nodeChild, cpuPercent: 2.0),
        root: root1,
        workspaceMatch: match,
        preferences: AppPreferences(),
        currentUID: 501
    )
    // Must preserve `Work/mentor-dmg/admin`, NOT overwrite with Git root `Work/mentor-dmg`!
    #expect(built1.rootWorkingDirectory == "/Users/user/Work/mentor-dmg/admin")
    #expect(built1.rootCommand == "/Users/user/.nvm/versions/node/v16.20.2/bin/npm run start")
    #expect(built1.processName == "npm run start")
    #expect(built1.workspaceID == "/Users/user/Work/mentor-dmg")
    #expect(
        ProcessTreeResolver.leadingToolchainBinDirectory(in: built1.rootCommand ?? "")
            == "/Users/user/.nvm/versions/node/v16.20.2/bin"
    )
    #expect(ProcessTreeResolver.commandsAreEquivalent(built1.rootCommand, "npm run start"))

    // Case 2: `npm --prefix admin run start` started from repo root `Work/mentor-dmg`
    // (npm sets process.title to `"npm run start"`, stripping `--prefix admin`, while child runs `admin/package.json`)
    var npmPrefixParent = npmParent
    npmPrefixParent.workingDirectory = "/Users/user/Work/mentor-dmg"
    let table2: [Int32: RawProcessInfo] = [8100: npmPrefixParent, 8120: nodeChild]
    let root2 = ProcessTreeResolver.resolveRoot(
        for: nodeChild,
        selfPID: 9999,
        isExecutableFile: { _ in false } // Even via RunnerEnvironment.execPath match alone
    ) { table2[$0] }
    #expect(root2.workingDirectory == "/Users/user/Work/mentor-dmg/admin")
    #expect(root2.command == "/Users/user/.nvm/versions/node/v16.20.2/bin/npm run start")
}

@Test func processTreeResolverPreservesScriptFileShellRootsDisplayNamesAndEquivalence() {
    // 1. Interactive -zsh -> /bin/sh ./local-minio/start-minio.sh -> minio
    let interactiveZsh = RawProcessInfo(
        pid: 4000,
        ppid: 3900,
        pgid: 4000,
        uid: 501,
        name: "zsh",
        executablePath: "/bin/zsh",
        workingDirectory: "/Users/dev/app",
        commandLine: "-zsh"
    )
    let minioScriptShell = RawProcessInfo(
        pid: 4100,
        ppid: 4000,
        pgid: 4100,
        uid: 501,
        name: "sh",
        executablePath: "/bin/sh",
        workingDirectory: "/Users/dev/app",
        commandLine: "/bin/sh ./local-minio/start-minio.sh"
    )
    let minioLeaf = RawProcessInfo(
        pid: 4120,
        ppid: 4100,
        pgid: 4100,
        uid: 501,
        name: "minio",
        executablePath: "/opt/homebrew/bin/minio",
        workingDirectory: "/Users/dev/app/local-minio",
        commandLine: "minio server ./data --address :9000"
    )
    let minioTable: [Int32: RawProcessInfo] = [
        4000: interactiveZsh,
        4100: minioScriptShell,
        4120: minioLeaf
    ]
    let minioRoot = ProcessTreeResolver.resolveRoot(for: minioLeaf, selfPID: 9999) { minioTable[$0] }
    #expect(minioRoot.rootPID == 4100)
    #expect(minioRoot.rootPGID == 4100)
    #expect(minioRoot.command == "/bin/sh ./local-minio/start-minio.sh")
    #expect(minioRoot.workingDirectory == "/Users/dev/app")
    #expect(minioRoot.rootProcessName == "start-minio.sh")

    // 2. DevBarApp -> /bin/zsh -lic "./run-local.sh rest-api" -> /bin/bash ./run-local.sh rest-api -> sh -c "..." -> rest-api
    let devBarProc = RawProcessInfo(
        pid: 9000,
        ppid: 1,
        pgid: 9000,
        uid: 501,
        name: "DevBarApp",
        executablePath: "/Applications/DevBar.app/Contents/MacOS/DevBarApp"
    )
    let boundaryLoginShell = RawProcessInfo(
        pid: 9010,
        ppid: 9000,
        pgid: 9010,
        uid: 501,
        name: "zsh",
        executablePath: "/bin/zsh",
        workingDirectory: "/Users/dev/app",
        commandLine: "/bin/zsh -lic \"./run-local.sh rest-api\""
    )
    let bashScriptShell = RawProcessInfo(
        pid: 9020,
        ppid: 9010,
        pgid: 9010,
        uid: 501,
        name: "bash",
        executablePath: "/bin/bash",
        workingDirectory: "/Users/dev/app",
        commandLine: "/bin/bash ./run-local.sh rest-api"
    )
    let inlineSubshell = RawProcessInfo(
        pid: 9030,
        ppid: 9020,
        pgid: 9010,
        uid: 501,
        name: "sh",
        executablePath: "/bin/sh",
        workingDirectory: "/Users/dev/app",
        commandLine: "sh -c \"exec ./bin/rest-api\""
    )
    let apiLeaf = RawProcessInfo(
        pid: 9040,
        ppid: 9030,
        pgid: 9010,
        uid: 501,
        name: "rest-api",
        executablePath: "/Users/dev/app/bin/rest-api",
        workingDirectory: "/Users/dev/app",
        commandLine: "./bin/rest-api"
    )
    let apiTable: [Int32: RawProcessInfo] = [
        9000: devBarProc,
        9010: boundaryLoginShell,
        9020: bashScriptShell,
        9030: inlineSubshell,
        9040: apiLeaf
    ]
    let apiRoot = ProcessTreeResolver.resolveRoot(for: apiLeaf, selfPID: 9999) { apiTable[$0] }
    #expect(apiRoot.rootPID == 9020)
    #expect(apiRoot.rootPGID == 9010)
    #expect(apiRoot.command == "/bin/bash ./run-local.sh rest-api")
    #expect(apiRoot.workingDirectory == "/Users/dev/app")
    #expect(apiRoot.rootProcessName == "run-local.sh rest-api")

    // 3. Display names & equivalence (including interpreter flags and subdirectory relative paths)
    #expect(ProcessTreeResolver.displayName(forCommand: "/bin/sh ./local-minio/start-minio.sh") == "start-minio.sh")
    #expect(ProcessTreeResolver.displayName(forCommand: "/bin/bash ./run-local.sh rest-api") == "run-local.sh rest-api")
    #expect(ProcessTreeResolver.displayName(forCommand: "bash -euo pipefail ./run-local.sh rest-api --watch") == "run-local.sh rest-api")

    #expect(ProcessTreeResolver.commandsAreEquivalent("./run-local.sh rest-api", "/bin/bash ./run-local.sh rest-api"))
    #expect(ProcessTreeResolver.commandsAreEquivalent("./run-local.sh rest-api", "bash -euo pipefail ./run-local.sh rest-api"))
    #expect(!ProcessTreeResolver.commandsAreEquivalent("./run-local.sh rest-api", "/bin/bash ./run-local.sh worker"))

    #expect(
        ProcessTreeResolver.commandsAreEquivalent(
            "./local-minio/start-minio.sh",
            lhsWorkingDirectory: "/Users/dev/app",
            "/bin/sh ./start-minio.sh",
            rhsWorkingDirectory: "/Users/dev/app/local-minio"
        )
    )
    #expect(
        !ProcessTreeResolver.commandsAreEquivalent(
            "./local-minio/start-minio.sh",
            lhsWorkingDirectory: "/Users/dev/app",
            "/bin/sh ./start-minio.sh",
            rhsWorkingDirectory: "/Users/dev/other"
        )
    )
    #expect(
        ProcessTreeResolver.unwrapShellCommandWrapper(
            "/bin/zsh -lic \"exec 1>&3 3>&-; export PATH=\\\"/opt/bin:$PATH\\\"; ./run-local.sh rest-api\""
        ) == "./run-local.sh rest-api"
    )
}

@Test func portClassifierRoutesAIAgentsMCPServersAndLocalLLMsWithDatabasePrecedence() {
    let webWorktree = WorktreeEntry(path: "/Users/dev/web-app", branch: "main", isMainWorktree: true)
    let webRepo = WorkspaceRepo(rootPath: "/Users/dev/web-app", worktrees: [webWorktree])
    let webMatch = WorkspaceMatch(repo: webRepo, worktree: webWorktree)

    let claudeNamedWorktree = WorktreeEntry(path: "/Users/dev/claude-clone", branch: "main", isMainWorktree: true)
    let claudeNamedRepo = WorkspaceRepo(rootPath: "/Users/dev/claude-clone", worktrees: [claudeNamedWorktree])
    let claudeNamedMatch = WorkspaceMatch(repo: claudeNamedRepo, worktree: claudeNamedWorktree)

    // 1. Claude disclaimer wrapper in a watched workspace -> .aiAgents (ListeningPort and SystemProcess)
    let claudeCommand = "/Applications/Claude.app/Contents/Helpers/disclaimer --pgroup -- \"/Users/dev/Library/Application Support/Claude/claude-code/2.1.0/claude\""
    let claudePort = ListeningPort(
        port: 62680,
        pid: 7001,
        processName: "disclaimer",
        executablePath: "/Applications/Claude.app/Contents/Helpers/disclaimer",
        workingDirectory: "/Users/dev/web-app",
        rootCommand: claudeCommand,
        rootWorkingDirectory: "/Users/dev/web-app",
        tier: .workspaceOwned,
        workspaceID: webWorktree.id,
        repoID: webRepo.id
    )
    #expect(PortClassifier.tab(for: claudePort) == .aiAgents)

    let claudeProc = SystemProcess(
        pid: 7001,
        name: "disclaimer",
        executablePath: "/Applications/Claude.app/Contents/Helpers/disclaimer",
        commandLine: claudeCommand,
        workingDirectory: "/Users/dev/web-app",
        listeningPorts: [62680]
    )
    #expect(
        PortClassifier.tab(
            for: claudeProc,
            hostPortsByPID: [7001: [claudePort]],
            workspaceMatch: webMatch
        ) == .aiAgents
    )

    // Non-AI disclaimer helper from an unrelated app stays .other
    let unrelatedDisclaimer = ListeningPort(
        port: 62681,
        pid: 7002,
        processName: "disclaimer",
        executablePath: "/Applications/OtherApp.app/Contents/Helpers/disclaimer",
        rootCommand: "/Applications/OtherApp.app/Contents/Helpers/disclaimer --pgroup -- /Applications/OtherApp.app/Contents/MacOS/helper",
        tier: .systemNoise
    )
    #expect(PortClassifier.tab(for: unrelatedDisclaimer) == .other)

    // 2. CLI/desktop AI agents, MCP servers, and local LLM host runtimes -> .aiAgents
    let hostAIExamples: [(name: String, execPath: String?, cmd: String?, tier: PortTier)] = [
        ("codex", "/opt/homebrew/bin/codex", "codex --port 4310", .workspaceOwned),
        ("gemini", "/opt/homebrew/bin/gemini", "gemini", .unattachedDev),
        ("opencode", "/Users/dev/.opencode/bin/opencode", "opencode serve", .workspaceOwned),
        ("aider", "/opt/homebrew/bin/aider", "aider --browser", .workspaceOwned),
        ("goose", "/opt/homebrew/bin/goose", "goose session", .workspaceOwned),
        ("cursor-agent", "/Applications/Cursor.app/Contents/Resources/app/bin/cursor-agent", "cursor-agent", .systemNoise),
        ("copilot-language-server", "/usr/local/bin/copilot-language-server", "copilot-language-server --stdio", .systemNoise),
        ("language_server_macos_arm", "/Applications/Antigravity.app/Contents/Resources/app/extensions/antigravity/bin/language_server_macos_arm", "language_server_macos_arm", .systemNoise),
        ("node", "/opt/homebrew/bin/node", "npx -y @modelcontextprotocol/server-filesystem /Users/dev/docs", .workspaceOwned),
        ("python3", "/opt/homebrew/bin/python3", "uvx mcp-server-fetch", .unattachedDev),
        ("python3", "/opt/homebrew/bin/python3", "python3 -m mlx_lm.server --port 8080", .systemNoise),
        ("python3", "/opt/homebrew/bin/python3", "python3 -m vllm.entrypoints.openai.api_server --port 8000", .systemNoise),
        ("ollama", "/usr/local/bin/ollama", "ollama serve", .systemNoise),
        ("llama-server", "/opt/homebrew/bin/llama-server", "llama-server -m model.gguf", .systemNoise),
        ("lmstudio", "/Applications/LM Studio.app/Contents/MacOS/LM Studio", nil, .systemNoise),
        ("litellm", "/Users/dev/.local/bin/litellm", "litellm --port 4000", .unattachedDev)
    ]

    for (idx, example) in hostAIExamples.enumerated() {
        let port = ListeningPort(
            port: UInt16(11000 + idx),
            pid: Int32(7100 + idx),
            processName: example.name,
            executablePath: example.execPath,
            rootCommand: example.cmd,
            tier: example.tier
        )
        #expect(PortClassifier.tab(for: port) == .aiAgents)

        let proc = SystemProcess(
            pid: Int32(7100 + idx),
            name: example.name,
            executablePath: example.execPath,
            commandLine: example.cmd,
            listeningPorts: [port.port]
        )
        #expect(
            PortClassifier.tab(
                for: proc,
                hostPortsByPID: [proc.pid: [port]],
                workspaceMatch: example.tier == .workspaceOwned ? webMatch : nil
            ) == .aiAgents
        )
    }

    // 3. Docker AI containers -> .aiAgents, while DB containers stay .databases and proxies stay .docker
    let ollamaDocker = ListeningPort(
        id: "compose:11434:ai-ollama",
        port: 11434,
        pid: 0,
        processName: "llm (compose)",
        tier: .unattachedDev,
        source: .composeService,
        composeProjectName: "ai-stack",
        composeServiceName: "llm",
        containerImageName: "ollama/ollama:latest"
    )
    #expect(PortClassifier.tab(for: ollamaDocker) == .aiAgents)

    let openWebUIDocker = ListeningPort(
        id: "compose:3005:ai-webui",
        port: 3005,
        pid: 0,
        processName: "open-webui (compose)",
        tier: .unattachedDev,
        source: .composeService,
        composeProjectName: "ai-stack",
        composeServiceName: "open-webui",
        containerImageName: "ghcr.io/open-webui/open-webui:main"
    )
    #expect(PortClassifier.tab(for: openWebUIDocker) == .aiAgents)
    #expect(PortClassifier.isAIAgentContainer(serviceName: "mcp-proxy-1", imageName: "custom/proxy:1.0", publishedPorts: []))
    #expect(PortClassifier.isAIAgentContainer(serviceName: "inference", imageName: "vllm/vllm-openai:v0.6", publishedPorts: []))

    // Database precedence over AI
    let qdrantHostPort = ListeningPort(
        port: 6333,
        pid: 7201,
        processName: "qdrant",
        executablePath: "/opt/homebrew/bin/qdrant",
        tier: .unattachedDev
    )
    #expect(PortClassifier.tab(for: qdrantHostPort) == .databases)
    #expect(!PortClassifier.isAIAgentPort(qdrantHostPort))

    let qdrantDockerPort = ListeningPort(
        id: "compose:6333:ai-vector",
        port: 6333,
        pid: 0,
        processName: "vector-db (compose)",
        tier: .unattachedDev,
        source: .composeService,
        composeProjectName: "ai-stack",
        composeServiceName: "qdrant",
        containerImageName: "qdrant/qdrant:latest"
    )
    #expect(PortClassifier.tab(for: qdrantDockerPort) == .databases)
    #expect(!PortClassifier.isAIAgentPort(qdrantDockerPort))

    // Container runtime proxy on 11434 still routes to .docker
    let dockerProxyOn11434 = ListeningPort(
        port: 11434,
        pid: 7202,
        processName: "com.docker.backend",
        executablePath: "/Applications/Docker.app/Contents/MacOS/com.docker.backend",
        tier: .systemNoise
    )
    #expect(PortClassifier.tab(for: dockerProxyOn11434) == .docker)

    // 4. Non-AI dev servers in AI-named workspace directories stay in .dev
    let nodeInClaudeDir = ListeningPort(
        port: 3000,
        pid: 7301,
        processName: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/claude-clone",
        rootCommand: "node /Users/dev/claude-clone/server.js",
        rootWorkingDirectory: "/Users/dev/claude-clone",
        tier: .workspaceOwned,
        workspaceID: claudeNamedWorktree.id,
        repoID: claudeNamedRepo.id
    )
    #expect(PortClassifier.tab(for: nodeInClaudeDir) == .dev)

    let viteInCodexDir = SystemProcess(
        pid: 7302,
        name: "vite",
        executablePath: "/opt/homebrew/bin/vite",
        commandLine: "vite --port 5173",
        workingDirectory: "/Users/dev/codex-api",
        listeningPorts: [5173]
    )
    #expect(PortClassifier.tab(for: viteInCodexDir, hostPortsByPID: [:], workspaceMatch: claudeNamedMatch) == .dev)

    let nodeInClaudeCodeDir = ListeningPort(
        port: 3002,
        pid: 7303,
        processName: "node",
        executablePath: "/opt/homebrew/bin/node",
        workingDirectory: "/Users/dev/claude-code",
        rootCommand: "node /Users/dev/claude-code/server.js",
        rootWorkingDirectory: "/Users/dev/claude-code",
        tier: .workspaceOwned,
        workspaceID: claudeNamedWorktree.id,
        repoID: claudeNamedRepo.id
    )
    #expect(PortClassifier.tab(for: nodeInClaudeCodeDir) == .dev)
}
