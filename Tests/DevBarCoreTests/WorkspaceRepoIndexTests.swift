import Foundation
import Testing
@testable import DevBarCore

private func gitExec(_ args: [String], cwd: URL) throws {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    proc.arguments = args
    proc.currentDirectoryURL = cwd
    var env = ProcessInfo.processInfo.environment
    env["GIT_AUTHOR_NAME"] = "Test"
    env["GIT_AUTHOR_EMAIL"] = "test@example.com"
    env["GIT_COMMITTER_NAME"] = "Test"
    env["GIT_COMMITTER_EMAIL"] = "test@example.com"
    proc.environment = env
    proc.standardOutput = Pipe()
    proc.standardError = Pipe()
    try proc.run()
    proc.waitUntilExit()
    #expect(proc.terminationStatus == 0)
}

private actor RepoChangeRecorder {
    var snapshots: [[WorkspaceRepo]] = []
    func record(_ repos: [WorkspaceRepo]) {
        snapshots.append(repos)
    }
    func latest() -> [WorkspaceRepo] {
        snapshots.last ?? []
    }
}

@Test func workspaceRepoIndexDetectsAdditionDeletionViaFSEventsAndUnwatchedAttribution() async throws {
    let baseTemp = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-index-\(UUID().uuidString)", isDirectory: true)
    let watchedRoot = baseTemp.appendingPathComponent("watched", isDirectory: true)
    let unwatchedRoot = baseTemp.appendingPathComponent("unwatched", isDirectory: true)
    try FileManager.default.createDirectory(at: watchedRoot, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: unwatchedRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: baseTemp) }

    let recorder = RepoChangeRecorder()
    let index = WorkspaceRepoIndex(debounceInterval: 0.08)
    await index.setOnChange { repos in
        Task { await recorder.record(repos) }
    }

    await index.configureWatchedRoots([watchedRoot.path])
    #expect(await index.allRepositories().isEmpty)

    // 1. Add a new repository inside watchedRoot and verify FSEvents auto-indexes it
    let addedRepoDir = watchedRoot.appendingPathComponent("alpha-api", isDirectory: true)
    try FileManager.default.createDirectory(at: addedRepoDir, withIntermediateDirectories: true)
    try gitExec(["init", "-b", "main"], cwd: addedRepoDir)
    try "init".write(to: addedRepoDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
    try gitExec(["add", "."], cwd: addedRepoDir)
    try gitExec(["commit", "-m", "init"], cwd: addedRepoDir)

    var foundAdded = false
    for _ in 0..<25 {
        let repos = await index.allRepositories()
        if repos.contains(where: { $0.name == "alpha-api" }) {
            foundAdded = true
            break
        }
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    #expect(foundAdded)

    // 2. Dynamic lookup for an unwatched repository + pruning when inactive
    let externalRepoDir = unwatchedRoot.appendingPathComponent("temp-service", isDirectory: true)
    let externalSubdir = externalRepoDir.appendingPathComponent("packages/web", isDirectory: true)
    try FileManager.default.createDirectory(at: externalSubdir, withIntermediateDirectories: true)
    try gitExec(["init", "-b", "feat/spike"], cwd: externalRepoDir)
    try "hi".write(to: externalRepoDir.appendingPathComponent("index.js"), atomically: true, encoding: .utf8)
    try gitExec(["add", "."], cwd: externalRepoDir)
    try gitExec(["commit", "-m", "spike"], cwd: externalRepoDir)

    let match = await index.resolveWorkspace(forWorkingDirectory: externalSubdir.path)
    let resolvedMatch = try #require(match)
    #expect(resolvedMatch.repo.name == "temp-service")
    #expect(resolvedMatch.repo.isDynamicallyDiscovered)
    #expect(resolvedMatch.worktree.branch == "feat/spike")
    #expect(await index.allRepositories().count == 2)

    await index.pruneDynamicWorkspaces(activePaths: [])
    #expect(await index.allRepositories().map(\.name) == ["alpha-api"])

    // 3. Delete watched repository from disk and verify FSEvents removes stale entry
    try FileManager.default.removeItem(at: addedRepoDir)

    var removedDeleted = false
    for _ in 0..<25 {
        let repos = await index.allRepositories()
        if repos.isEmpty {
            removedDeleted = true
            break
        }
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    #expect(removedDeleted)

    await index.stopWatching()
}
