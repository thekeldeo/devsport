import Foundation
import Testing
@testable import DevBarCore

private func runGitInTest(_ args: [String], cwd: URL) throws {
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
    let errPipe = Pipe()
    proc.standardError = errPipe
    try proc.run()
    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()
    if proc.terminationStatus != 0 {
        let msg = String(data: errData, encoding: .utf8) ?? "git failed"
        Issue.record("git \(args.joined(separator: " ")) failed: \(msg)")
    }
}

@Test func workspaceScannerIndexesLinkedWorktreesDetachedHeadAndComposeManifests() throws {
    let tempRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-ws-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let mainRepoDir = tempRoot.appendingPathComponent("my-saas", isDirectory: true)
    try FileManager.default.createDirectory(at: mainRepoDir, withIntermediateDirectories: true)

    try runGitInTest(["init", "-b", "main"], cwd: mainRepoDir)
    try "services:\n  db:\n    image: postgres:16\n"
        .write(to: mainRepoDir.appendingPathComponent("compose.yaml"), atomically: true, encoding: .utf8)
    try "hello".write(to: mainRepoDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
    try runGitInTest(["add", "."], cwd: mainRepoDir)
    try runGitInTest(["commit", "-m", "initial"], cwd: mainRepoDir)

    let featureWorktreeDir = tempRoot.appendingPathComponent("my-saas-billing", isDirectory: true)
    try runGitInTest(["worktree", "add", "-b", "feat/billing", featureWorktreeDir.path], cwd: mainRepoDir)
    try "version: '3'\n"
        .write(to: featureWorktreeDir.appendingPathComponent("docker-compose.yml"), atomically: true, encoding: .utf8)

    let detachedWorktreeDir = tempRoot.appendingPathComponent("my-saas-detached", isDirectory: true)
    try runGitInTest(["worktree", "add", "--detach", detachedWorktreeDir.path, "HEAD"], cwd: mainRepoDir)

    let scanner = WorkspaceScanner()
    let repos = scanner.scanWorkspaceRoots([tempRoot.path])

    #expect(repos.count == 1)
    let repo = try #require(repos.first)
    #expect(repo.name == "my-saas")
    #expect(repo.rootPath == CanonicalPath.resolve(mainRepoDir.path))
    #expect(repo.worktrees.count == 3)

    let mainWT = try #require(repo.worktrees.first { $0.path == CanonicalPath.resolve(mainRepoDir.path) })
    #expect(mainWT.branch == "main")
    #expect(!mainWT.isDetachedHead)
    #expect(mainWT.isMainWorktree)
    #expect(mainWT.composeManifestPaths == [CanonicalPath.resolve(mainRepoDir.appendingPathComponent("compose.yaml").path)])

    let billingWT = try #require(repo.worktrees.first { $0.path == CanonicalPath.resolve(featureWorktreeDir.path) })
    #expect(billingWT.branch == "feat/billing")
    #expect(!billingWT.isDetachedHead)
    #expect(!billingWT.isMainWorktree)
    #expect(
        billingWT.composeManifestPaths == [
            CanonicalPath.resolve(featureWorktreeDir.appendingPathComponent("compose.yaml").path),
            CanonicalPath.resolve(featureWorktreeDir.appendingPathComponent("docker-compose.yml").path)
        ]
    )

    let detachedWT = try #require(repo.worktrees.first { $0.path == CanonicalPath.resolve(detachedWorktreeDir.path) })
    #expect(detachedWT.isDetachedHead)
    #expect(detachedWT.branch.count == 7)
}
