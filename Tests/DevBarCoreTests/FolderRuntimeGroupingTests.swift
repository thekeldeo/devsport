import Foundation
import Testing
@testable import DevBarCore

private struct StubGroupingPortProbe: PortProbing {
    let samples: [RawPortSample]

    func scanListeners() -> [RawPortSample] {
        samples
    }

    func inspectProcess(pid: Int32) -> RawProcessInfo? {
        samples.first { $0.process.pid == pid }?.process
    }
}

private struct InMemoryGroupingPreferencesStore: PreferencesPersisting {
    let preferences: AppPreferences
    func load() -> AppPreferences { preferences }
    func save(_ preferences: AppPreferences) throws {}
}

@MainActor
@Test func folderGroupsUnifyGitWorktreesAndNonGitFoldersWhileSeparatingBackgroundServices() async throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-folder-grouping-\(UUID().uuidString)", isDirectory: true)
    let codeRoot = tempBase.appendingPathComponent("code", isDirectory: true)
    let gitRepoDir = codeRoot.appendingPathComponent("my-saas", isDirectory: true)
    let gitWebSubdir = gitRepoDir.appendingPathComponent("apps/web", isDirectory: true)
    let nonGitInfraDir = tempBase.appendingPathComponent("docker/local-infra", isDirectory: true)
    let nonGitScratchDir = tempBase.appendingPathComponent("scratch/demo-api", isDirectory: true)

    try FileManager.default.createDirectory(at: gitWebSubdir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: nonGitInfraDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: nonGitScratchDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    // Initialize a Git repo in my-saas on branch feat/billing
    var env = ProcessInfo.processInfo.environment
    env["GIT_AUTHOR_NAME"] = "Dev"
    env["GIT_AUTHOR_EMAIL"] = "dev@example.com"
    env["GIT_COMMITTER_NAME"] = "Dev"
    env["GIT_COMMITTER_EMAIL"] = "dev@example.com"

    func git(_ args: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = args
        proc.currentDirectoryURL = gitRepoDir
        proc.environment = env
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)
    }

    try git(["init", "-b", "feat/billing"])
    try "services:\n  db:\n    image: postgres:16\n"
        .write(to: gitRepoDir.appendingPathComponent("compose.yaml"), atomically: true, encoding: .utf8)
    try git(["add", "."])
    try git(["commit", "-m", "init"])

    let canonicalGitRepo = CanonicalPath.resolve(gitRepoDir.path)
    let canonicalNonGitInfra = CanonicalPath.resolve(nonGitInfraDir.path)
    let canonicalNonGitScratch = CanonicalPath.resolve(nonGitScratchDir.path)

    let stubProbe = StubGroupingPortProbe(samples: [
        // 1. Git worktree subdirectory process on :3000
        RawPortSample(
            port: 3000,
            process: RawProcessInfo(
                pid: 1001,
                ppid: 1,
                pgid: 1001,
                uid: 501,
                name: "node",
                executablePath: "/opt/homebrew/bin/node",
                workingDirectory: gitWebSubdir.path,
                commandLine: "pnpm dev"
            )
        ),
        // 2. Non-Git scratch folder process on :4000
        RawPortSample(
            port: 4000,
            process: RawProcessInfo(
                pid: 1002,
                ppid: 1,
                pgid: 1002,
                uid: 501,
                name: "python3",
                executablePath: "/usr/bin/python3",
                workingDirectory: nonGitScratchDir.path,
                commandLine: "python3 -m http.server 4000"
            )
        ),
        // 3. Global Homebrew Redis daemon running from /opt/homebrew/var/db/redis on :6379
        RawPortSample(
            port: 6379,
            process: RawProcessInfo(
                pid: 1003,
                ppid: 1,
                pgid: 1003,
                uid: 501,
                name: "redis-server",
                executablePath: "/opt/homebrew/bin/redis-server",
                workingDirectory: "/opt/homebrew/var/db/redis"
            )
        ),
        // 4. Daemon running from root / on :5433
        RawPortSample(
            port: 5433,
            process: RawProcessInfo(
                pid: 1004,
                ppid: 1,
                pgid: 1004,
                uid: 501,
                name: "postgres",
                executablePath: "/opt/homebrew/bin/postgres",
                workingDirectory: "/"
            )
        ),
        // 5. Daemon with nil workingDirectory on :8080
        RawPortSample(
            port: 8080,
            process: RawProcessInfo(
                pid: 1005,
                ppid: 1,
                pgid: 1005,
                uid: 501,
                name: "caddy",
                executablePath: "/opt/homebrew/bin/caddy",
                workingDirectory: nil
            )
        ),
        // 6. System noise listener (must not appear in folderGroups or backgroundServicePorts)
        RawPortSample(
            port: 5000,
            process: RawProcessInfo(
                pid: 1006,
                ppid: 1,
                pgid: 1006,
                uid: 501,
                name: "ControlCenter",
                executablePath: "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter",
                workingDirectory: "/"
            )
        )
    ])

    let store = RuntimeStore(
        preferencesStore: InMemoryGroupingPreferencesStore(
            preferences: AppPreferences(watchedWorkspaceRoots: [codeRoot.path])
        ),
        portProbe: stubProbe
    )
    await store.repoIndex.configureWatchedRoots([codeRoot.path])

    let composeStacks: [ComposeStack] = [
        ComposeStack(
            projectName: "my-saas",
            workingDirectory: canonicalGitRepo,
            manifestPath: "\(canonicalGitRepo)/compose.yaml",
            workspaceID: canonicalGitRepo,
            repoID: canonicalGitRepo,
            status: .running,
            services: [
                ComposeServiceInstance(containerID: "c1", serviceName: "db", state: "running", publishedPorts: [5432])
            ]
        ),
        ComposeStack(
            projectName: "local-infra",
            workingDirectory: canonicalNonGitInfra,
            manifestPath: "\(canonicalNonGitInfra)/compose.yaml",
            workspaceID: nil,
            repoID: nil,
            status: .running,
            services: [
                ComposeServiceInstance(containerID: "c2", serviceName: "minio", state: "running", publishedPorts: [9000])
            ]
        )
    ]
    let composePorts: [ListeningPort] = [
        ListeningPort(
            id: "compose:5432:c1:db",
            port: 5432,
            pid: 0,
            processName: "db (compose)",
            workingDirectory: canonicalGitRepo,
            rootWorkingDirectory: canonicalGitRepo,
            tier: .workspaceOwned,
            source: .composeService,
            workspaceID: canonicalGitRepo,
            repoID: canonicalGitRepo,
            composeProjectName: "my-saas",
            composeServiceName: "db",
            isRestartable: false
        ),
        ListeningPort(
            id: "compose:9000:c2:minio",
            port: 9000,
            pid: 0,
            processName: "minio (compose)",
            workingDirectory: canonicalNonGitInfra,
            rootWorkingDirectory: canonicalNonGitInfra,
            tier: .unattachedDev,
            source: .composeService,
            workspaceID: nil,
            repoID: nil,
            composeProjectName: "local-infra",
            composeServiceName: "minio",
            isRestartable: false
        )
    ]

    await store.applyComposeSnapshot(stacks: composeStacks, ports: composePorts, daemonOnline: true)

    // Verify 3 folder groups: demo-api, local-infra, my-saas
    let groups = store.folderGroups
    #expect(groups.map(\.folderName) == ["demo-api", "local-infra", "my-saas"])

    // 1. Git worktree group combines :3000 host process from apps/web + :5432 Compose service + branch badge
    let mySaas = try #require(groups.first { $0.folderPath == canonicalGitRepo })
    #expect(mySaas.worktree?.branch == "feat/billing")
    #expect(mySaas.ports.map(\.port) == [3000, 5432])
    #expect(mySaas.composeStacks.map(\.projectName) == ["my-saas"])

    // 2. Non-Git Compose stack folder group retains stack controls and :9000 port without Git metadata
    let localInfra = try #require(groups.first { $0.folderPath == canonicalNonGitInfra })
    #expect(localInfra.worktree == nil)
    #expect(localInfra.repo == nil)
    #expect(localInfra.ports.map(\.port) == [9000])
    #expect(localInfra.composeStacks.map(\.projectName) == ["local-infra"])
    #expect(localInfra.composeStacks.first?.status == .running)

    // 3. Non-Git process folder group
    let demoAPI = try #require(groups.first { $0.folderPath == canonicalNonGitScratch })
    #expect(demoAPI.worktree == nil)
    #expect(demoAPI.ports.map(\.port) == [4000])
    #expect(demoAPI.composeStacks.isEmpty)

    // 4. Background services exclude / and system-daemon directories (and exclude systemNoise)
    #expect(store.backgroundServicePorts.map(\.port) == [5433, 6379, 8080])
    #expect(store.systemNoisePorts.map(\.port) == [5000])

    // 5. Unified runtimeLayout matches project groups and groups background + systemNoise ports by app under Other
    let layout = store.runtimeLayout
    #expect(layout.projects.map(\.title) == ["demo-api", "local-infra", "my-saas"])
    let layoutMySaas = try #require(layout.projects.first { $0.id == .project(folderPath: canonicalGitRepo) })
    #expect(layoutMySaas.ports.map(\.port) == [3000, 5432])
    #expect(layoutMySaas.composeStacks.map(\.projectName) == ["my-saas"])

    #expect(layout.other.map(\.title) == ["caddy", "ControlCenter", "postgres", "redis-server"])
    #expect(layout.other.flatMap(\.ports).map(\.port).sorted() == [5000, 5433, 6379, 8080])
}

@Test func folderRuntimeGroupAbbreviatesHomeDirectoryAndFiltersSystemDaemonPaths() {
    #expect(
        FolderRuntimeGroup.abbreviateHomePath("/Users/dev/work/api", homeDirectory: "/Users/dev")
            == "~/work/api"
    )
    #expect(
        FolderRuntimeGroup.abbreviateHomePath("/Users/dev", homeDirectory: "/Users/dev")
            == "~"
    )
    #expect(
        FolderRuntimeGroup.abbreviateHomePath("/Volumes/Projects/api", homeDirectory: "/Users/dev")
            == "/Volumes/Projects/api"
    )

    // Excluded root and system-daemon paths
    #expect(!RuntimeStore.isProjectFolderPath(nil))
    #expect(!RuntimeStore.isProjectFolderPath(""))
    #expect(!RuntimeStore.isProjectFolderPath("/"))
    #expect(!RuntimeStore.isProjectFolderPath("/var/run"))
    #expect(!RuntimeStore.isProjectFolderPath("/private/var/db"))
    #expect(!RuntimeStore.isProjectFolderPath("/opt/homebrew/var/db/redis"))
    #expect(!RuntimeStore.isProjectFolderPath("/usr/local/var/postgres"))
    #expect(!RuntimeStore.isProjectFolderPath("/System/Library"))
    #expect(!RuntimeStore.isProjectFolderPath("/Library/Application Support"))
    #expect(!RuntimeStore.isProjectFolderPath("/usr/bin"))
    #expect(!RuntimeStore.isProjectFolderPath("/bin"))
    #expect(!RuntimeStore.isProjectFolderPath("/sbin"))
    #expect(!RuntimeStore.isProjectFolderPath("/etc"))
    #expect(!RuntimeStore.isProjectFolderPath("/private/etc"))

    // Allowed user/project paths
    #expect(RuntimeStore.isProjectFolderPath("/Users/dev/code/my-saas"))
    #expect(RuntimeStore.isProjectFolderPath("/Volumes/Data/docker/local-infra"))
}
