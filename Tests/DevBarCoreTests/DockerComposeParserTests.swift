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
    #expect(saasStack.services.map(\.imageName) == ["postgres:16-alpine", "redis:7-alpine"])

    let pgPort = try! #require(snapshot.ports.first { $0.port == 5432 })
    #expect(pgPort.tier == .workspaceOwned)
    #expect(pgPort.source == .composeService)
    #expect(pgPort.workspaceID == billingWT.id)
    #expect(pgPort.composeServiceName == "postgres")
    #expect(pgPort.containerImageName == "postgres:16-alpine")

    let mailPort = try! #require(snapshot.ports.first { $0.port == 8025 })
    #expect(mailPort.tier == .unattachedDev)
    #expect(mailPort.composeProjectName == "other-stack")
    #expect(mailPort.containerImageName == "mailhog/mailhog")
}

@Test func dockerComposeParserRetainsStandaloneContainerImageAndSidebarItems() throws {
    let fixture = """
    {"ID":"d4e5f6a1b2c3","Image":"minio/minio:latest","Labels":"","Names":"local-minio","Ports":"0.0.0.0:9000->9000/tcp, 0.0.0.0:9001->9001/tcp","State":"running","Status":"Up 5 minutes"}
    {"ID":"e5f6a1b2c3d4","Image":"nginx:alpine","Labels":"","Names":"web-proxy","Ports":"80/tcp","State":"exited","Status":"Exited (0) 2 minutes ago"}
    """

    let snapshot = DockerComposeParser.parseDockerPSJSONLines(fixture, repositories: [])

    #expect(snapshot.stacks.isEmpty)
    #expect(snapshot.ports.map(\.port) == [9000, 9001])

    let minioPort = try #require(snapshot.ports.first { $0.port == 9000 })
    #expect(minioPort.id == "compose:9000:d4e5f6a1b2c3")
    #expect(minioPort.composeProjectName == nil)
    #expect(minioPort.composeServiceName == "local-minio")
    #expect(minioPort.containerImageName == "minio/minio:latest")

    #expect(snapshot.standaloneContainers.count == 2)
    let minioContainer = try #require(snapshot.standaloneContainers.first { $0.containerID == "d4e5f6a1b2c3" })
    #expect(minioContainer.serviceName == "local-minio")
    #expect(minioContainer.imageName == "minio/minio:latest")
    #expect(minioContainer.publishedPorts == [9000, 9001])
    #expect(minioContainer.state == "running")

    let stoppedNginx = try #require(snapshot.standaloneContainers.first { $0.containerID == "e5f6a1b2c3d4" })
    #expect(stoppedNginx.serviceName == "web-proxy")
    #expect(stoppedNginx.imageName == "nginx:alpine")
    #expect(stoppedNginx.publishedPorts.isEmpty)
    #expect(stoppedNginx.state == "exited")
}

@Test func dockerComposeParserReportsTransitionsWithoutPublishingInactivePorts() throws {
    let fixture = """
    {"ID":"a1","Labels":"com.docker.compose.project=api,com.docker.compose.project.working_dir=/tmp/api,com.docker.compose.service=web","Ports":"127.0.0.1:8080->80/tcp","State":"running"}
    {"ID":"a2","Labels":"com.docker.compose.project=api,com.docker.compose.project.working_dir=/tmp/api,com.docker.compose.service=worker","Ports":"127.0.0.1:5432->5432/tcp","State":"restarting"}
    {"ID":"b1","Labels":"com.docker.compose.project=search,com.docker.compose.project.working_dir=/tmp/search,com.docker.compose.service=search","Ports":"127.0.0.1:9200->9200/tcp","State":"removing"}
    {"ID":"c1","Labels":"com.docker.compose.project=stopped,com.docker.compose.project.working_dir=/tmp/stopped,com.docker.compose.service=old","Ports":"127.0.0.1:8081->80/tcp","State":"exited"}
    {"ID":"d1","Labels":"","Names":"standalone","Ports":"127.0.0.1:6379->6379/tcp","State":"restarting"}
    """

    let snapshot = DockerComposeParser.parseDockerPSJSONLines(fixture, repositories: [])
    let restartingStack = try #require(snapshot.stacks.first { $0.projectName == "api" })
    #expect(restartingStack.status == .transitioning)
    #expect(restartingStack.services.first { $0.serviceName == "worker" }?.publishedPorts == [5432])
    #expect(snapshot.stacks.first { $0.projectName == "search" }?.status == .transitioning)
    #expect(snapshot.stacks.first { $0.projectName == "stopped" }?.status == .stopped)
    #expect(snapshot.standaloneContainers.first?.publishedPorts == [6379])
    #expect(snapshot.ports.map(\.port) == [8080])
}
