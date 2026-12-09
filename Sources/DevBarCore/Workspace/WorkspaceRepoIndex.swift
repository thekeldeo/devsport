import Foundation

public struct WorkspaceMatch: Equatable, Sendable {
    public let repo: WorkspaceRepo
    public let worktree: WorktreeEntry

    public init(repo: WorkspaceRepo, worktree: WorktreeEntry) {
        self.repo = repo
        self.worktree = worktree
    }
}

public actor WorkspaceRepoIndex {
    private let scanner: WorkspaceScanner
    private let debounceInterval: TimeInterval
    private var watcher: FSEventsWatcher?

    private var watchedRoots: [String] = []
    private var watchedReposByID: [String: WorkspaceRepo] = [:]
    private var dynamicReposByID: [String: WorkspaceRepo] = [:]
    private var nonGitCache: Set<String> = []
    private var onChangeHandler: (@Sendable ([WorkspaceRepo]) -> Void)?

    public init(
        scanner: WorkspaceScanner = WorkspaceScanner(),
        debounceInterval: TimeInterval = 0.25
    ) {
        self.scanner = scanner
        self.debounceInterval = debounceInterval
    }

    public func setOnChange(_ handler: (@Sendable ([WorkspaceRepo]) -> Void)?) {
        self.onChangeHandler = handler
    }

    public func configureWatchedRoots(_ roots: [String]) {
        let normalizedRoots = Array(Set(roots.map(CanonicalPath.resolve))).sorted()
        self.watchedRoots = normalizedRoots
        self.nonGitCache.removeAll()
        rescanWatchedRootsInternal()
        startWatcher()
    }

    public func refreshWatchedRoots() {
        nonGitCache.removeAll()
        rescanWatchedRootsInternal()
    }

    public func stopWatching() {
        watcher?.stop()
        watcher = nil
    }

    public func allRepositories() -> [WorkspaceRepo] {
        var merged = watchedReposByID
        for (id, dynamicRepo) in dynamicReposByID where merged[id] == nil {
            merged[id] = dynamicRepo
        }
        return merged.values.sorted {
            if $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedSame {
                return $0.rootPath < $1.rootPath
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    public func resolveWorkspace(forWorkingDirectory rawPath: String?) -> WorkspaceMatch? {
        guard let rawPath, !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let path = CanonicalPath.resolve(rawPath)

        if let watchedMatch = Self.findLongestWorktreeMatch(for: path, in: watchedReposByID.values) {
            return watchedMatch
        }
        if let dynamicMatch = Self.findLongestWorktreeMatch(for: path, in: dynamicReposByID.values) {
            return dynamicMatch
        }
        if nonGitCache.contains(path) {
            return nil
        }

        if let discovered = scanner.inspectGitRepository(at: path, isDynamicallyDiscovered: true) {
            dynamicReposByID[discovered.id] = discovered
            notifyChange()
            return Self.findLongestWorktreeMatch(for: path, in: [discovered])
        } else {
            nonGitCache.insert(path)
            return nil
        }
    }

    public func pruneDynamicWorkspaces(activePaths: Set<String>) {
        guard !dynamicReposByID.isEmpty else { return }
        let normalizedActive = activePaths.map(CanonicalPath.resolve)

        var removedAny = false
        for (repoID, repo) in dynamicReposByID {
            let stillActive = normalizedActive.contains { activePath in
                repo.worktrees.contains { wt in
                    Self.path(activePath, isInsideWorktree: wt.path)
                }
            }
            if !stillActive {
                dynamicReposByID.removeValue(forKey: repoID)
                removedAny = true
            }
        }
        if removedAny {
            notifyChange()
        }
    }

    private func startWatcher() {
        watcher?.stop()
        guard !watchedRoots.isEmpty else {
            watcher = nil
            return
        }
        let newWatcher = FSEventsWatcher(debounceInterval: debounceInterval) { [weak self] changedPaths in
            guard let self else { return }
            let relevant = changedPaths.contains { Self.isRelevantFilesystemChange($0) }
            guard relevant else { return }
            Task {
                await self.refreshWatchedRoots()
            }
        }
        newWatcher.watch(paths: watchedRoots)
        self.watcher = newWatcher
    }

    private func rescanWatchedRootsInternal() {
        let scanned = scanner.scanWorkspaceRoots(watchedRoots)
        var updated: [String: WorkspaceRepo] = [:]
        for repo in scanned {
            updated[repo.id] = repo
            dynamicReposByID.removeValue(forKey: repo.id)
        }
        if updated != watchedReposByID {
            watchedReposByID = updated
            notifyChange()
        } else {
            notifyChange()
        }
    }

    private func notifyChange() {
        guard let onChangeHandler else { return }
        let snapshot = allRepositories()
        onChangeHandler(snapshot)
    }

    private static func isRelevantFilesystemChange(_ path: String) -> Bool {
        let components = path.split(separator: "/").map(String.init)
        for component in components {
            if component == "node_modules" || component == ".build" || component == "DerivedData" {
                return false
            }
        }
        return true
    }

    public nonisolated static func match(
        forWorkingDirectory rawPath: String?,
        in repos: [WorkspaceRepo]
    ) -> WorkspaceMatch? {
        guard let rawPath, !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return findLongestWorktreeMatch(for: CanonicalPath.resolve(rawPath), in: repos)
    }

    private static func findLongestWorktreeMatch<C: Collection>(
        for targetPath: String,
        in repos: C
    ) -> WorkspaceMatch? where C.Element == WorkspaceRepo {
        var bestMatch: WorkspaceMatch?
        var bestLength = -1

        for repo in repos {
            for wt in repo.worktrees {
                if path(targetPath, isInsideWorktree: wt.path), wt.path.count > bestLength {
                    bestLength = wt.path.count
                    bestMatch = WorkspaceMatch(repo: repo, worktree: wt)
                }
            }
        }
        return bestMatch
    }

    private static func path(_ candidate: String, isInsideWorktree worktreePath: String) -> Bool {
        if worktreePath == "/" {
            return true
        }
        return candidate == worktreePath || candidate.hasPrefix(worktreePath + "/")
    }
}
