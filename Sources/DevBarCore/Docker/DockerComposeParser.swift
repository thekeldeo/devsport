import Foundation

public struct DockerCLIResolver: Sendable {
    public var homeDirectory: String

    public init(homeDirectory: String = NSHomeDirectory()) {
        self.homeDirectory = homeDirectory
    }

    public func candidatePaths(environmentPATH: String? = ProcessInfo.processInfo.environment["PATH"]) -> [String] {
        var candidates: [String] = []
        if let environmentPATH, !environmentPATH.isEmpty {
            for dir in environmentPATH.split(separator: ":").map(String.init) where !dir.isEmpty {
                candidates.append((dir as NSString).appendingPathComponent("docker"))
            }
        }
        let wellKnown = [
            "/opt/homebrew/bin/docker",
            "/usr/local/bin/docker",
            (homeDirectory as NSString).appendingPathComponent(".orbstack/bin/docker"),
            (homeDirectory as NSString).appendingPathComponent(".docker/bin/docker"),
            "/Applications/OrbStack.app/Contents/MacOS/xbin/docker",
            "/Applications/Docker.app/Contents/Resources/bin/docker"
        ]
        candidates.append(contentsOf: wellKnown)

        var seen = Set<String>()
        var deduplicated: [String] = []
        for raw in candidates {
            let expanded = WorktreeEntry.normalizePath(raw)
            if seen.insert(expanded).inserted {
                deduplicated.append(expanded)
            }
        }
        return deduplicated
    }

    public func resolve(
        environmentPATH: String? = ProcessInfo.processInfo.environment["PATH"],
        loginShellPATHProvider: (() -> String?)? = nil,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        for candidate in candidatePaths(environmentPATH: environmentPATH) {
            if isExecutable(candidate) {
                return candidate
            }
        }
        let loginPATH = loginShellPATHProvider?() ?? Self.queryLoginShellPATH()
        if let loginPATH {
            for candidate in candidatePaths(environmentPATH: loginPATH) {
                if isExecutable(candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    private static func queryLoginShellPATH() -> String? {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        guard FileManager.default.isExecutableFile(atPath: shell) else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: shell)
        proc.arguments = ["-lc", "printf '%s' \"$PATH\""]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = Pipe()
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return nil }
        let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (path?.isEmpty == false) ? path : nil
    }
}

public struct ParsedComposeSnapshot: Equatable, Sendable {
    public var stacks: [ComposeStack]
    public var ports: [ListeningPort]
    public var standaloneContainers: [ConsoleSidebarContainerItem]

    public init(
        stacks: [ComposeStack],
        ports: [ListeningPort],
        standaloneContainers: [ConsoleSidebarContainerItem] = []
    ) {
        self.stacks = stacks
        self.ports = ports
        self.standaloneContainers = standaloneContainers
    }
}

public enum DockerComposeParser {
    private struct RawDockerPSRow: Decodable {
        let ID: String
        let Names: String?
        let Image: String?
        let State: String?
        let Status: String?
        let Ports: String?
        let Labels: String?
    }

    public static func parseDockerPSJSONLines(
        _ output: String,
        repositories: [WorkspaceRepo]
    ) -> ParsedComposeSnapshot {
        let decoder = JSONDecoder()

        struct GroupKey: Hashable {
            let workingDir: String
            let projectName: String
        }

        struct MutableStackGroup {
            var projectName: String
            var workingDir: String
            var manifestPath: String?
            var services: [ComposeServiceInstance] = []
        }

        var groupsByKey: [GroupKey: MutableStackGroup] = [:]
        var standalonePorts: [ListeningPort] = []
        var standaloneContainers: [ConsoleSidebarContainerItem] = []

        for rawLine in output.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.first == "{",
                  let data = trimmed.data(using: .utf8),
                  let row = try? decoder.decode(RawDockerPSRow.self, from: data)
            else {
                continue
            }

            let labels = parseLabels(row.Labels ?? "")
            let state = (row.State ?? (row.Status?.lowercased().hasPrefix("up") == true ? "running" : "stopped")).lowercased()
            let isRunning = (state == "running")
            let publishedPorts = (isRunning || state == "restarting") ? parsePublishedTCPPorts(row.Ports ?? "") : []
            let rawImage = row.Image?.trimmingCharacters(in: .whitespacesAndNewlines)
            let imageName = (rawImage?.isEmpty == false) ? rawImage : nil

            if let project = labels["com.docker.compose.project"],
               let rawWorkingDir = labels["com.docker.compose.project.working_dir"],
               !project.isEmpty, !rawWorkingDir.isEmpty {
                let normalizedWorkingDir = normalizeComparablePath(rawWorkingDir)
                let configFile = labels["com.docker.compose.project.config_files"]?
                    .split(separator: ",")
                    .first
                    .map { normalizeComparablePath(String($0)) }
                let serviceName = labels["com.docker.compose.service"] ?? row.Names ?? row.ID

                let key = GroupKey(workingDir: normalizedWorkingDir, projectName: project)
                var group = groupsByKey[key] ?? MutableStackGroup(
                    projectName: project,
                    workingDir: normalizedWorkingDir,
                    manifestPath: configFile
                )
                if group.manifestPath == nil, let configFile {
                    group.manifestPath = configFile
                }
                group.services.append(
                    ComposeServiceInstance(
                        containerID: row.ID,
                        serviceName: serviceName,
                        imageName: imageName,
                        state: state,
                        publishedPorts: publishedPorts
                    )
                )
                groupsByKey[key] = group
            } else {
                let trimmedName = row.Names?.trimmingCharacters(in: .whitespacesAndNewlines)
                let containerLabel = (trimmedName?.isEmpty == false ? trimmedName : nil) ?? imageName ?? row.ID
                standaloneContainers.append(
                    ConsoleSidebarContainerItem(
                        containerID: row.ID,
                        projectName: "Standalone",
                        serviceName: containerLabel,
                        imageName: imageName,
                        state: state,
                        publishedPorts: publishedPorts,
                        workingDirectory: ""
                    )
                )
                if isRunning, !publishedPorts.isEmpty {
                    for hostPort in publishedPorts {
                        standalonePorts.append(
                            ListeningPort(
                                id: "compose:\(hostPort):\(row.ID)",
                                port: hostPort,
                                pid: 0,
                                processName: "\(containerLabel) (container)",
                                tier: .unattachedDev,
                                source: .composeService,
                                composeServiceName: containerLabel,
                                containerImageName: imageName,
                                isRestartable: false
                            )
                        )
                    }
                }
            }
        }

        var stacks: [ComposeStack] = []
        var attributedPorts: [ListeningPort] = standalonePorts

        for group in groupsByKey.values {
            let match = matchWorkspace(forWorkingDirectory: group.workingDir, in: repositories)
            let runningCount = group.services.filter { $0.state == "running" }.count
            let status: ComposeStack.Status
            if group.services.contains(where: { $0.state == "restarting" || $0.state == "removing" }) {
                status = .transitioning
            } else if runningCount == 0 {
                status = .stopped
            } else if runningCount == group.services.count {
                status = .running
            } else {
                status = .partial
            }

            let stack = ComposeStack(
                projectName: group.projectName,
                workingDirectory: group.workingDir,
                manifestPath: group.manifestPath,
                workspaceID: match?.worktree.id,
                repoID: match?.repo.id,
                status: status,
                services: group.services.sorted { $0.serviceName < $1.serviceName }
            )
            stacks.append(stack)

            let tier: PortTier = (match != nil) ? .workspaceOwned : .unattachedDev
            for service in stack.services where service.state == "running" {
                for hostPort in service.publishedPorts {
                    attributedPorts.append(
                        ListeningPort(
                            id: "compose:\(hostPort):\(service.containerID):\(service.serviceName)",
                            port: hostPort,
                            pid: 0,
                            processName: "\(service.serviceName) (compose)",
                            workingDirectory: group.workingDir,
                            rootWorkingDirectory: group.workingDir,
                            tier: tier,
                            source: .composeService,
                            workspaceID: match?.worktree.id,
                            repoID: match?.repo.id,
                            composeProjectName: group.projectName,
                            composeServiceName: service.serviceName,
                            containerImageName: service.imageName,
                            isRestartable: false
                        )
                    )
                }
            }
        }

        stacks.sort { $0.projectName.localizedCaseInsensitiveCompare($1.projectName) == .orderedAscending }
        attributedPorts.sort { $0.port < $1.port }
        standaloneContainers.sort { $0.serviceName.localizedCaseInsensitiveCompare($1.serviceName) == .orderedAscending }
        return ParsedComposeSnapshot(
            stacks: stacks,
            ports: attributedPorts,
            standaloneContainers: standaloneContainers
        )
    }

    public static func parseLabels(_ rawLabels: String) -> [String: String] {
        guard !rawLabels.isEmpty else { return [:] }
        var map: [String: String] = [:]
        for part in rawLabels.split(separator: ",", omittingEmptySubsequences: true) {
            guard let eqIdx = part.firstIndex(of: "=") else { continue }
            let key = String(part[..<eqIdx]).trimmingCharacters(in: .whitespaces)
            let value = String(part[part.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
            if !key.isEmpty {
                map[key] = value
            }
        }
        return map
    }

    public static func parsePublishedTCPPorts(_ rawPorts: String) -> [UInt16] {
        guard !rawPorts.isEmpty else { return [] }
        var ports = Set<UInt16>()

        for entry in rawPorts.split(separator: ",") {
            let segment = entry.trimmingCharacters(in: .whitespaces)
            guard let arrowRange = segment.range(of: "->") else { continue }
            let targetSide = String(segment[arrowRange.upperBound...]).lowercased()
            if targetSide.contains("/udp") {
                continue
            }
            let hostSide = String(segment[..<arrowRange.lowerBound])
            guard let colonIdx = hostSide.lastIndex(of: ":") else { continue }
            let portSpec = String(hostSide[hostSide.index(after: colonIdx)...])

            if let dashIdx = portSpec.firstIndex(of: "-"),
               let startPort = UInt16(portSpec[..<dashIdx]),
               let endPort = UInt16(portSpec[portSpec.index(after: dashIdx)...]),
               startPort <= endPort, (endPort - startPort) <= 32 {
                for p in startPort...endPort where p > 0 {
                    ports.insert(p)
                }
            } else if let singlePort = UInt16(portSpec), singlePort > 0 {
                ports.insert(singlePort)
            }
        }

        return ports.sorted()
    }

    private static func matchWorkspace(
        forWorkingDirectory workingDir: String,
        in repositories: [WorkspaceRepo]
    ) -> WorkspaceMatch? {
        let target = normalizeComparablePath(workingDir)
        var best: WorkspaceMatch?
        var bestLen = -1

        for repo in repositories {
            for wt in repo.worktrees {
                let wtNorm = normalizeComparablePath(wt.path)
                if target == wtNorm || target.hasPrefix(wtNorm + "/") {
                    if wtNorm.count > bestLen {
                        bestLen = wtNorm.count
                        best = WorkspaceMatch(repo: repo, worktree: wt)
                    }
                }
            }
        }
        return best
    }

    private static func normalizeComparablePath(_ path: String) -> String {
        if FileManager.default.fileExists(atPath: path) {
            return CanonicalPath.resolve(path)
        }
        return WorktreeEntry.normalizePath(path)
    }
}
