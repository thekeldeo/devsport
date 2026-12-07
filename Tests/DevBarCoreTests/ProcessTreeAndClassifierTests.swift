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
