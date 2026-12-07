import Foundation

public enum ComposeAction: String, Equatable, Sendable {
    case start
    case stop
    case restart
}

public struct DockerCommandResult: Equatable, Sendable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String

    public init(exitCode: Int32, stdout: String = "", stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public protocol DockerCLIRunning: Sendable {
    func resolveDockerExecutable() -> String?
    func runCommand(
        executable: String,
        arguments: [String],
        currentDirectory: String?
    ) async throws -> DockerCommandResult
    func streamEvents(
        executable: String,
        arguments: [String]
    ) -> AsyncThrowingStream<String, Error>
    func streamLogs(
        executable: String,
        arguments: [String]
    ) -> AsyncThrowingStream<String, Error>
}

public extension DockerCLIRunning {
    func streamLogs(
        executable: String,
        arguments: [String]
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }
}

public struct SystemDockerCLIRunner: DockerCLIRunning {
    private let resolver: DockerCLIResolver

    public init(resolver: DockerCLIResolver = DockerCLIResolver()) {
        self.resolver = resolver
    }

    public func resolveDockerExecutable() -> String? {
        resolver.resolve()
    }

    public func runCommand(
        executable: String,
        arguments: [String],
        currentDirectory: String?
    ) async throws -> DockerCommandResult {
        try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            if let currentDirectory {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: currentDirectory, isDirectory: &isDir), isDir.boolValue {
                    process.currentDirectoryURL = URL(fileURLWithPath: currentDirectory, isDirectory: true)
                }
            }
            process.environment = Self.augmentedEnvironment(forExecutable: executable)

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            try process.run()
            let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            return DockerCommandResult(
                exitCode: process.terminationStatus,
                stdout: String(data: stdoutData, encoding: .utf8) ?? "",
                stderr: String(data: stderrData, encoding: .utf8) ?? ""
            )
        }.value
    }

    public func streamEvents(
        executable: String,
        arguments: [String]
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = Self.augmentedEnvironment(forExecutable: executable)

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            final class LineAccumulator: @unchecked Sendable {
                private let lock = NSLock()
                private var partial = ""

                func consume(_ chunk: String) -> [String] {
                    lock.lock()
                    defer { lock.unlock() }
                    let combined = partial + chunk.replacingOccurrences(of: "\r\n", with: "\n")
                    var parts = combined.components(separatedBy: "\n")
                    partial = parts.popLast() ?? ""
                    return parts.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                }
            }

            let accumulator = LineAccumulator()
            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    continuation.finish()
                    return
                }
                if let text = String(data: data, encoding: .utf8) {
                    for line in accumulator.consume(text) {
                        continuation.yield(line)
                    }
                }
            }

            process.terminationHandler = { terminated in
                outPipe.fileHandleForReading.readabilityHandler = nil
                if terminated.terminationStatus == 0 {
                    continuation.finish()
                } else {
                    let errData = errPipe.fileHandleForReading.availableData
                    let msg = String(data: errData, encoding: .utf8) ?? "docker events exited"
                    continuation.finish(throwing: DockerComposeError.daemonOffline(msg))
                }
            }

            continuation.onTermination = { _ in
                outPipe.fileHandleForReading.readabilityHandler = nil
                if process.isRunning {
                    process.terminate()
                }
            }

            do {
                try process.run()
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                continuation.finish(throwing: error)
            }
        }
    }

    public func streamLogs(
        executable: String,
        arguments: [String]
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = Self.augmentedEnvironment(forExecutable: executable)

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            final class DualLineAccumulator: @unchecked Sendable {
                private let lock = NSLock()
                private var partialOut = ""
                private var partialErr = ""
                private var lastErrChunk = ""

                func consumeOut(_ chunk: String) -> [String] {
                    lock.lock()
                    defer { lock.unlock() }
                    let combined = partialOut + chunk.replacingOccurrences(of: "\r\n", with: "\n")
                    var parts = combined.components(separatedBy: "\n")
                    partialOut = parts.popLast() ?? ""
                    return parts
                }

                func consumeErr(_ chunk: String) -> [String] {
                    lock.lock()
                    defer { lock.unlock() }
                    lastErrChunk = chunk
                    let combined = partialErr + chunk.replacingOccurrences(of: "\r\n", with: "\n")
                    var parts = combined.components(separatedBy: "\n")
                    partialErr = parts.popLast() ?? ""
                    return parts
                }

                func flushRemaining() -> [String] {
                    lock.lock()
                    defer { lock.unlock() }
                    var result: [String] = []
                    if !partialOut.isEmpty {
                        result.append(partialOut)
                        partialOut = ""
                    }
                    if !partialErr.isEmpty {
                        result.append(partialErr)
                        partialErr = ""
                    }
                    return result
                }

                func latestErr() -> String {
                    lock.lock()
                    defer { lock.unlock() }
                    return lastErrChunk.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }

            let accumulator = DualLineAccumulator()

            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                if let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                    for line in accumulator.consumeOut(text) {
                        continuation.yield(line)
                    }
                }
            }

            errPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                if let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                    for line in accumulator.consumeErr(text) {
                        continuation.yield(line)
                    }
                }
            }

            process.terminationHandler = { terminated in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil

                let remOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                if let text = String(data: remOut, encoding: .utf8) ?? String(data: remOut, encoding: .isoLatin1),
                   !text.isEmpty {
                    for line in accumulator.consumeOut(text) {
                        continuation.yield(line)
                    }
                }
                let remErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                if let text = String(data: remErr, encoding: .utf8) ?? String(data: remErr, encoding: .isoLatin1),
                   !text.isEmpty {
                    for line in accumulator.consumeErr(text) {
                        continuation.yield(line)
                    }
                }
                for trailing in accumulator.flushRemaining() {
                    continuation.yield(trailing)
                }

                if terminated.terminationStatus == 0 || terminated.terminationReason == .uncaughtSignal {
                    continuation.finish()
                } else {
                    let msg = accumulator.latestErr()
                    continuation.finish(throwing: DockerComposeError.commandFailed(msg))
                }
            }

            continuation.onTermination = { _ in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                if process.isRunning {
                    process.terminate()
                }
            }

            do {
                try process.run()
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                continuation.finish(throwing: error)
            }
        }
    }

    private static func augmentedEnvironment(forExecutable executable: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let execDir = URL(fileURLWithPath: executable).deletingLastPathComponent().path
        let extraDirs = [execDir, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        let existing = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>()
        var merged: [String] = []
        for dir in (extraDirs + existing) where !dir.isEmpty {
            if seen.insert(dir).inserted {
                merged.append(dir)
            }
        }
        env["PATH"] = merged.joined(separator: ":")
        return env
    }
}

public enum DockerComposeError: Error, LocalizedError, Equatable, Sendable {
    case cliNotFound
    case daemonOffline(String)
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .cliNotFound:
            return "Docker CLI was not found on this Mac."
        case let .daemonOffline(reason):
            return "Container runtime is offline: \(reason)"
        case let .commandFailed(stderr):
            return stderr.isEmpty ? "Docker Compose command failed." : stderr
        }
    }
}

public struct ComposeRuntimeUpdate: Equatable, Sendable {
    public var stacks: [ComposeStack]
    public var ports: [ListeningPort]
    public var isDaemonOnline: Bool

    public init(stacks: [ComposeStack], ports: [ListeningPort], isDaemonOnline: Bool) {
        self.stacks = stacks
        self.ports = ports
        self.isDaemonOnline = isDaemonOnline
    }
}

public actor DockerComposeService {
    public static let eventArguments = [
        "events",
        "--filter", "type=container",
        "--format", "{{json .}}"
    ]
    public static let psArguments = [
        "ps",
        "-a",
        "--format", "{{json .}}"
    ]

    private let runner: any DockerCLIRunning
    private let offlineRetryInterval: TimeInterval
    private let eventDebounceInterval: TimeInterval

    private var monitorTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    private var repositoriesProvider: @Sendable () async -> [WorkspaceRepo]
    private var onUpdateHandler: (@Sendable (ComposeRuntimeUpdate) -> Void)?
    private var cachedDockerPath: String?
    private var lastUpdate = ComposeRuntimeUpdate(stacks: [], ports: [], isDaemonOnline: false)

    public init(
        runner: any DockerCLIRunning = SystemDockerCLIRunner(),
        offlineRetryInterval: TimeInterval = 15.0,
        eventDebounceInterval: TimeInterval = 0.12,
        repositoriesProvider: @escaping @Sendable () async -> [WorkspaceRepo] = { [] }
    ) {
        self.runner = runner
        self.offlineRetryInterval = max(0.05, offlineRetryInterval)
        self.eventDebounceInterval = max(0.02, eventDebounceInterval)
        self.repositoriesProvider = repositoriesProvider
    }

    public func setRepositoriesProvider(_ provider: @escaping @Sendable () async -> [WorkspaceRepo]) {
        self.repositoriesProvider = provider
    }

    public func setOnUpdate(_ handler: (@Sendable (ComposeRuntimeUpdate) -> Void)?) {
        self.onUpdateHandler = handler
    }

    public func currentState() -> ComposeRuntimeUpdate {
        lastUpdate
    }

    public func startMonitoring() {
        guard monitorTask == nil else { return }
        monitorTask = Task { [weak self] in
            await self?.runMonitorLoop()
        }
    }

    public func stopMonitoring() {
        debounceTask?.cancel()
        debounceTask = nil
        monitorTask?.cancel()
        monitorTask = nil
    }

    @discardableResult
    public func refreshSnapshot() async -> ComposeRuntimeUpdate {
        guard let dockerPath = resolveDockerPath() else {
            let offline = ComposeRuntimeUpdate(stacks: [], ports: [], isDaemonOnline: false)
            publish(offline)
            return offline
        }

        do {
            let result = try await runner.runCommand(
                executable: dockerPath,
                arguments: Self.psArguments,
                currentDirectory: nil
            )
            guard result.exitCode == 0 else {
                let offline = ComposeRuntimeUpdate(stacks: [], ports: [], isDaemonOnline: false)
                publish(offline)
                return offline
            }

            let repos = await repositoriesProvider()
            let parsed = DockerComposeParser.parseDockerPSJSONLines(result.stdout, repositories: repos)
            let online = ComposeRuntimeUpdate(
                stacks: parsed.stacks,
                ports: parsed.ports,
                isDaemonOnline: true
            )
            publish(online)
            return online
        } catch {
            let offline = ComposeRuntimeUpdate(stacks: [], ports: [], isDaemonOnline: false)
            publish(offline)
            return offline
        }
    }

    public func streamContainerLogs(
        containerID: String,
        tailLines: Int = 400
    ) -> AsyncThrowingStream<String, Error> {
        guard let dockerPath = resolveDockerPath() else {
            return AsyncThrowingStream { continuation in
                continuation.finish(throwing: DockerComposeError.cliNotFound)
            }
        }
        return runner.streamLogs(
            executable: dockerPath,
            arguments: ["logs", "--tail", String(max(1, tailLines)), "-f", containerID]
        )
    }

    public func performAction(_ action: ComposeAction, on stack: ComposeStack) async throws {
        guard let dockerPath = resolveDockerPath() else {
            throw DockerComposeError.cliNotFound
        }
        let invocation = Self.buildComposeInvocation(action: action, stack: stack)
        let result = try await runner.runCommand(
            executable: dockerPath,
            arguments: invocation.arguments,
            currentDirectory: invocation.workingDirectory
        )
        if result.exitCode != 0 {
            let errText = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw DockerComposeError.commandFailed(errText)
        }
        _ = await refreshSnapshot()
    }

    public static func buildComposeInvocation(
        action: ComposeAction,
        stack: ComposeStack
    ) -> (arguments: [String], workingDirectory: String) {
        var args = ["compose"]
        if let manifest = stack.manifestPath, !manifest.isEmpty {
            args += ["-f", manifest]
        }
        switch action {
        case .start:
            args += ["up", "-d"]
        case .stop:
            if !stack.projectName.isEmpty {
                args += ["-p", stack.projectName]
            }
            args.append("stop")
        case .restart:
            if !stack.projectName.isEmpty {
                args += ["-p", stack.projectName]
            }
            args.append("restart")
        }
        return (args, stack.workingDirectory)
    }

    private func runMonitorLoop() async {
        while !Task.isCancelled {
            let initial = await refreshSnapshot()
            if !initial.isDaemonOnline {
                if !(await sleepUnlessCancelled(seconds: offlineRetryInterval)) {
                    break
                }
                continue
            }

            guard let dockerPath = resolveDockerPath() else {
                if !(await sleepUnlessCancelled(seconds: offlineRetryInterval)) {
                    break
                }
                continue
            }

            let stream = runner.streamEvents(executable: dockerPath, arguments: Self.eventArguments)
            do {
                for try await line in stream {
                    if Task.isCancelled { break }
                    if Self.isRelevantContainerEvent(line) {
                        scheduleDebouncedRefresh()
                    }
                }
            } catch {
                if Task.isCancelled { break }
            }

            if Task.isCancelled { break }
            publish(ComposeRuntimeUpdate(stacks: [], ports: [], isDaemonOnline: false))
            if !(await sleepUnlessCancelled(seconds: offlineRetryInterval)) {
                break
            }
        }
    }

    private func scheduleDebouncedRefresh() {
        debounceTask?.cancel()
        let delay = eventDebounceInterval
        debounceTask = Task { [weak self] in
            let ns = UInt64(delay * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
            guard !Task.isCancelled, let self else { return }
            _ = await self.refreshSnapshot()
        }
    }

    private static func isRelevantContainerEvent(_ jsonLine: String) -> Bool {
        guard let data = jsonLine.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return true
        }
        let status = ((obj["Action"] as? String) ?? (obj["status"] as? String) ?? "").lowercased()
        let relevantActions: Set<String> = [
            "start", "stop", "die", "destroy", "kill", "pause", "unpause", "restart", "create"
        ]
        if status.isEmpty {
            return true
        }
        return relevantActions.contains(status)
    }

    private func resolveDockerPath() -> String? {
        if let cached = cachedDockerPath {
            return cached
        }
        let resolved = runner.resolveDockerExecutable()
        cachedDockerPath = resolved
        return resolved
    }

    private func publish(_ update: ComposeRuntimeUpdate) {
        lastUpdate = update
        onUpdateHandler?(update)
    }

    private func sleepUnlessCancelled(seconds: TimeInterval) async -> Bool {
        do {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return !Task.isCancelled
        } catch {
            return false
        }
    }
}
