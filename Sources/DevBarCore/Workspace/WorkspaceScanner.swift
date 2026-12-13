import Foundation
import os

public enum CanonicalPath {
    private static let cache = OSAllocatedUnfairLock(initialState: [String: String]())

    public static func resolve(_ rawPath: String) -> String {
        if let cached = cache.withLock({ $0[rawPath] }) {
            return cached
        }
        let expanded = (rawPath as NSString).expandingTildeInPath
        let resolved = URL(fileURLWithPath: expanded)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
        let normalized = (resolved.count > 1 && resolved.hasSuffix("/"))
            ? String(resolved.dropLast())
            : resolved
        cache.withLock { map in
            if map.count >= 4096 {
                map.removeAll(keepingCapacity: true)
            }
            map[rawPath] = normalized
        }
        return normalized
    }
}

public struct ParsedWorktreeRecord: Equatable, Sendable {
    public var path: String
    public var headSHA: String
    public var branchRef: String?
    public var isDetached: Bool
    public var isBare: Bool

    public var displayBranch: String {
        if let branchRef {
            let prefix = "refs/heads/"
            if branchRef.hasPrefix(prefix) {
                return String(branchRef.dropFirst(prefix.count))
            }
            return branchRef
        }
        if !headSHA.isEmpty {
            return String(headSHA.prefix(7))
        }
        return "HEAD"
    }
}

public enum GitWorktreePorcelainParser {
    public static func parse(_ output: String) -> [ParsedWorktreeRecord] {
        var records: [ParsedWorktreeRecord] = []
        var currentPath: String?
        var currentHead = ""
        var currentBranch: String?
        var currentDetached = false
        var currentBare = false

        func flush() {
            guard let path = currentPath, !path.isEmpty else { return }
            records.append(
                ParsedWorktreeRecord(
                    path: CanonicalPath.resolve(path),
                    headSHA: currentHead,
                    branchRef: currentBranch,
                    isDetached: currentDetached || currentBranch == nil,
                    isBare: currentBare
                )
            )
            currentPath = nil
            currentHead = ""
            currentBranch = nil
            currentDetached = false
            currentBare = false
        }

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty {
                flush()
                continue
            }
            if line.hasPrefix("worktree ") {
                if currentPath != nil {
                    flush()
                }
                currentPath = String(line.dropFirst("worktree ".count))
            } else if line.hasPrefix("HEAD ") {
                currentHead = String(line.dropFirst("HEAD ".count))
            } else if line.hasPrefix("branch ") {
                currentBranch = String(line.dropFirst("branch ".count))
            } else if line == "detached" {
                currentDetached = true
            } else if line == "bare" {
                currentBare = true
            }
        }
        flush()
        return records
    }
}

public struct WorkspaceScanner: Sendable {
    public static let composeManifestFilenames = [
        "compose.yaml",
        "compose.yml",
        "docker-compose.yaml",
        "docker-compose.yml"
    ]

    private static let skippedDirectoryNames: Set<String> = [
        ".git",
        "node_modules",
        ".build",
        "build",
        "DerivedData",
        "Pods",
        "vendor",
        ".venv",
        "venv",
        "target",
        ".next",
        "dist"
    ]

    public var maxDepth: Int
    public var gitExecutablePath: String

    public init(maxDepth: Int = 3, gitExecutablePath: String = "/usr/bin/git") {
        self.maxDepth = max(1, maxDepth)
        self.gitExecutablePath = gitExecutablePath
    }

    public func scanWorkspaceRoots(_ roots: [String]) -> [WorkspaceRepo] {
        let fm = FileManager.default
        var candidateGitDirs: [String] = []

        for rawRoot in roots {
            let root = CanonicalPath.resolve(rawRoot)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            collectGitCheckoutPaths(at: root, currentDepth: 0, into: &candidateGitDirs)
        }

        var reposByMainRoot: [String: WorkspaceRepo] = [:]
        for candidate in candidateGitDirs {
            guard let repo = inspectGitRepository(at: candidate, isDynamicallyDiscovered: false) else {
                continue
            }
            if reposByMainRoot[repo.id] == nil {
                reposByMainRoot[repo.id] = repo
            }
        }

        return reposByMainRoot.values.sorted {
            if $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedSame {
                return $0.rootPath < $1.rootPath
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    public func inspectGitRepository(at anyPathInsideWorktree: String, isDynamicallyDiscovered: Bool) -> WorkspaceRepo? {
        let resolvedPath = CanonicalPath.resolve(anyPathInsideWorktree)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolvedPath, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }

        guard let porcelainOutput = runGit(arguments: ["-C", resolvedPath, "worktree", "list", "--porcelain"]) else {
            return nil
        }

        let parsed = GitWorktreePorcelainParser.parse(porcelainOutput)
        let checkouts = parsed.filter { !$0.isBare }
        guard !checkouts.isEmpty else {
            return nil
        }

        let fm = FileManager.default
        let mainRepoPath = parsed.first?.path ?? checkouts[0].path
        var worktreeEntries: [WorktreeEntry] = []

        for (index, item) in checkouts.enumerated() {
            var wtDir: ObjCBool = false
            guard fm.fileExists(atPath: item.path, isDirectory: &wtDir), wtDir.boolValue else {
                continue
            }
            let manifests = Self.detectComposeManifests(in: item.path)
            worktreeEntries.append(
                WorktreeEntry(
                    path: item.path,
                    branch: item.displayBranch,
                    isDetachedHead: item.isDetached,
                    isMainWorktree: index == 0,
                    composeManifestPaths: manifests
                )
            )
        }

        guard !worktreeEntries.isEmpty else {
            return nil
        }

        return WorkspaceRepo(
            rootPath: mainRepoPath,
            worktrees: worktreeEntries,
            isDynamicallyDiscovered: isDynamicallyDiscovered
        )
    }

    public static func detectComposeManifests(in directoryPath: String) -> [String] {
        let fm = FileManager.default
        let baseURL = URL(fileURLWithPath: CanonicalPath.resolve(directoryPath), isDirectory: true)
        var found: [String] = []

        for filename in composeManifestFilenames {
            let candidateURL = baseURL.appendingPathComponent(filename, isDirectory: false)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidateURL.path, isDirectory: &isDir), !isDir.boolValue {
                found.append(CanonicalPath.resolve(candidateURL.path))
            }
        }
        return found.sorted()
    }

    private func collectGitCheckoutPaths(at dirPath: String, currentDepth: Int, into results: inout [String]) {
        let fm = FileManager.default
        let gitMarker = (dirPath as NSString).appendingPathComponent(".git")
        if fm.fileExists(atPath: gitMarker) {
            results.append(dirPath)
            return
        }

        guard currentDepth < maxDepth else {
            return
        }

        guard let children = try? fm.contentsOfDirectory(atPath: dirPath) else {
            return
        }

        for child in children.sorted() {
            if child.hasPrefix(".") || Self.skippedDirectoryNames.contains(child) {
                continue
            }
            let childPath = (dirPath as NSString).appendingPathComponent(child)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: childPath, isDirectory: &isDir), isDir.boolValue {
                collectGitCheckoutPaths(at: childPath, currentDepth: currentDepth + 1, into: &results)
            }
        }
    }

    private func runGit(arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: gitExecutablePath)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}
