import Foundation
import Testing
@testable import DevBarCore

@Test func dockerCLIResolverSearchesEnvironmentHomebrewUsrLocalAndOrbStack() {
    let resolver = DockerCLIResolver(homeDirectory: "/Users/dev")

    // 1. Resolves ~/.orbstack/bin/docker when Homebrew / usr/local are absent
    let orbStackResolved = resolver.resolve(
        environmentPATH: "/usr/bin:/bin",
        loginShellPATHProvider: { nil },
        isExecutable: { path in path == "/Users/dev/.orbstack/bin/docker" }
    )
    #expect(orbStackResolved == "/Users/dev/.orbstack/bin/docker")

    // 2. Resolves via login shell PATH when process environment PATH is minimal (LSUIElement GUI app)
    let loginResolved = resolver.resolve(
        environmentPATH: "/usr/bin:/bin",
        loginShellPATHProvider: { "/Users/dev/.local/docker-cli:/usr/bin" },
        isExecutable: { path in path == "/Users/dev/.local/docker-cli/docker" }
    )
    #expect(loginResolved == "/Users/dev/.local/docker-cli/docker")
}

@Test func dockerComposeParserCorrelatesDockerDesktopAndOrbStackFixturesToWorkspaces() {
    let billingWT = WorktreeEntry(
        path: "/Users/dev/code/my-saas",
        branch: "feat/billing",
        isMainWorktree: true,
        composeManifestPaths: ["/Users/dev/code/my-saas/compose.yaml"]
    )
    let saasRepo = WorkspaceRepo(rootPath: "/Users/dev/code/my-saas", worktrees: [billingWT])

    // Recorded JSON-lines fixture modeling Docker Desktop & OrbStack `docker ps -a --format '{{json .}}'`
    let fixture = """
    {"ID":"a1b2c3d4e5f6","Image":"postgres:16-alpine","Labels":"com.docker.compose.config-hash=111,com.docker.compose.project=my-saas,com.docker.compose.project.config_files=/Users/dev/code/my-saas/compose.yaml,com.docker.compose.project.working_dir=/Users/dev/code/my-saas,com.docker.compose.service=postgres","Names":"my-saas-postgres-1","Ports":"0.0.0.0:5432->5432/tcp, [::]:5432->5432/tcp","State":"running","Status":"Up 8 minutes"}
    {"ID":"b2c3d4e5f6a1","Image":"redis:7-alpine","Labels":"com.docker.compose.project=my-saas,com.docker.compose.project.config_files=/Users/dev/code/my-saas/compose.yaml,com.docker.compose.project.working_dir=/Users/dev/code/my-saas,com.docker.compose.service=redis","Names":"my-saas-redis-1","Ports":"127.0.0.1:6379->6379/tcp, 6379/udp","State":"running","Status":"Up 8 minutes"}
    {"ID":"c3d4e5f6a1b2","Image":"mailhog/mailhog","Labels":"dev.orbstack.domains=mail.local,com.docker.compose.project=other-stack,com.docker.compose.project.working_dir=/Users/dev/unindexed/mail,com.docker.compose.service=mailhog","Names":"other-stack-mailhog-1","Ports":"0.0.0.0:8025->8025/tcp","State":"running","Status":"Up 2 minutes"}
    """

    let snapshot = DockerComposeParser.parseDockerPSJSONLines(fixture, repositories: [saasRepo])

    #expect(snapshot.stacks.count == 2)
    let saasStack = try! #require(snapshot.stacks.first { $0.projectName == "my-saas" })
    #expect(saasStack.status == .running)
    #expect(saasStack.workspaceID == billingWT.id)
    #expect(saasStack.repoID == saasRepo.id)
    #expect(saasStack.manifestPath == "/Users/dev/code/my-saas/compose.yaml")
    #expect(saasStack.services.map(\.serviceName) == ["postgres", "redis"])

    let pgPort = try! #require(snapshot.ports.first { $0.port == 5432 })
    #expect(pgPort.tier == .workspaceOwned)
    #expect(pgPort.source == .composeService)
    #expect(pgPort.workspaceID == billingWT.id)
    #expect(pgPort.composeServiceName == "postgres")

    let mailPort = try! #require(snapshot.ports.first { $0.port == 8025 })
    #expect(mailPort.tier == .unattachedDev)
    #expect(mailPort.composeProjectName == "other-stack")
}
