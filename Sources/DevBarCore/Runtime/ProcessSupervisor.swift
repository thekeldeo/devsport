import CProcSupport
import Darwin
import Foundation

public struct TerminationOutcome: Equatable, Sendable {
    public var escalatedToSIGKILL: Bool
    public var portReleased: Bool

    public init(escalatedToSIGKILL: Bool, portReleased: Bool) {
        self.escalatedToSIGKILL = escalatedToSIGKILL
        self.portReleased = portReleased
    }
}

public enum SupervisorError: Error, LocalizedError, Equatable, Sendable {
    case missingCommand
    case invalidWorkingDirectory(String)
    case spawnFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingCommand:
            return "No restart command is available for this port."
        case let .invalidWorkingDirectory(path):
            return "Working directory does not exist: \(path)"
        case let .spawnFailed(cmd):
            return "Failed to launch command in login shell: \(cmd)"
        }
    }
}

public actor ProcessSupervisor {
    public static let defaultGracePeriod: TimeInterval = 3.0

    private let portProbe: any PortProbing
    private let shellPathOverride: String?
    private let shellFlag: String
    private var processesByID: [String: SupervisedProcess] = [:]
    private var partialLinesByID: [String: [UInt8]] = [:]
    private var readPipesByID: [String: (pid: Int32, pipe: Pipe)] = [:]
    private var outputHandler: (@Sendable (String, Date, [String], UInt64) async -> Void)?
    private var outputPublication: Task<Void, Never>?
    private var onChangeHandler: (@Sendable ([SupervisedProcess]) -> Void)?

    public init(
        portProbe: any PortProbing = PortProbe(),
        shellPathOverride: String? = nil,
        shellFlag: String = "-lic"
    ) {
        self.portProbe = portProbe
        self.shellPathOverride = shellPathOverride
        self.shellFlag = shellFlag
    }

    #if CONSOLE_BENCHMARK
    public func benchmarkChunk(_ chunk: String, source: Int = 0, command: String = "node") async {
        let key = "fixture-\(source)"
        let pid = Int32(100000 + source)
        if processesByID[key] == nil {
            processesByID[key] = SupervisedProcess(id: key, port: UInt16(3000 + source), workspacePath: "/tmp",
                command: command, pid: pid, pgid: pid, state: .running)
        }
        await appendStreamChunk(entryID: key, childPID: pid, chunk: Array(chunk.utf8)[...])
    }
    #endif

    func setOutputHandler(_ handler: @escaping @Sendable (String, Date, [String], UInt64) async -> Void) {
        outputHandler = handler
    }

    public func setOnChange(_ handler: (@Sendable ([SupervisedProcess]) -> Void)?) {
        self.onChangeHandler = handler
    }

    public func allSupervisedProcesses() -> [SupervisedProcess] {
        processesByID.values.sorted { $0.startedAt > $1.startedAt }
    }

    public func activeSupervisedProcesses() -> [SupervisedProcess] {
        processesByID.values
            .filter { $0.state == .running || $0.state == .starting }
            .sorted { $0.startedAt > $1.startedAt }
    }

    public func supervisedProcess(forPort port: UInt16, workspacePath: String?) -> SupervisedProcess? {
        if let workspacePath {
            let normalized = CanonicalPath.resolve(workspacePath)
            if let exact = processesByID.values.first(where: {
                $0.port == port && CanonicalPath.resolve($0.workspacePath) == normalized
            }) {
                return exact
            }
        }
        return processesByID.values.first { $0.port == port }
    }

    public func supervisedProcess(id: String) -> SupervisedProcess? {
        processesByID[id]
    }

    public func supervisedProcess(
        workspacePath: String,
        command: String,
        port: UInt16?
    ) -> SupervisedProcess? {
        let normalizedDir = CanonicalPath.resolve(workspacePath)
        let normalizedCmd = PortHistoryItem.normalizeCommand(command)
        let sorted = allSupervisedProcesses()

        func matches(_ proc: SupervisedProcess) -> Bool {
            guard CanonicalPath.resolve(proc.workspacePath) == normalizedDir else {
                return false
            }
            if let port, proc.port == port {
                return true
            }
            if normalizedCmd != nil && ProcessTreeResolver.commandsAreEquivalent(proc.command, command) {
                return true
            }
            return false
        }

        if let active = sorted.first(where: { ($0.state == .running || $0.state == .starting) && matches($0) }) {
            return active
        }
        return sorted.first(where: matches)
    }

    @discardableResult
    public func terminateSupervised(
        id: String,
        gracePeriod: TimeInterval = ProcessSupervisor.defaultGracePeriod
    ) async -> TerminationOutcome? {
        guard var proc = processesByID[id] else {
            return nil
        }
        guard proc.state == .running || proc.state == .starting, let pid = proc.pid, pid > 0 else {
            return TerminationOutcome(escalatedToSIGKILL: false, portReleased: true)
        }

        proc.state = .stopping
        processesByID[id] = proc
        notifyChange()

        let outcome = await terminateTargets(
            pid: pid,
            rootPID: pid,
            pgid: proc.pgid ?? pid,
            port: proc.port,
            gracePeriod: gracePeriod
        )
        if var latest = processesByID[id], latest.state == .stopping {
            latest.state = .exited
            processesByID[id] = latest
            notifyChange()
        }
        return outcome
    }

    @discardableResult
    public func terminateSupervised(
        ids: [String],
        gracePeriod: TimeInterval = ProcessSupervisor.defaultGracePeriod
    ) async -> [String: TerminationOutcome] {
        var results: [String: TerminationOutcome] = [:]
        await withTaskGroup(of: (String, TerminationOutcome?).self) { group in
            for id in Set(ids) {
                group.addTask {
                    let outcome = await self.terminateSupervised(id: id, gracePeriod: gracePeriod)
                    return (id, outcome)
                }
            }
            for await (id, outcome) in group {
                if let outcome {
                    results[id] = outcome
                }
            }
        }
        return results
    }

    @discardableResult
    public func terminate(
        port: ListeningPort,
        gracePeriod: TimeInterval = ProcessSupervisor.defaultGracePeriod
    ) async -> TerminationOutcome {
        let tracked = supervisedProcess(forPort: port.port, workspacePath: port.rootWorkingDirectory ?? port.workingDirectory)
            ?? processesByID.values.first(where: { proc in
                guard proc.state == .running || proc.state == .starting else { return false }
                if let pid = proc.pid, pid > 0, (pid == port.pid || pid == port.rootPID) {
                    return true
                }
                if let pgid = proc.pgid, pgid > 1, pgid == port.pgid {
                    return true
                }
                return false
            })
        if var updated = tracked {
            updated.state = .stopping
            processesByID[updated.id] = updated
            notifyChange()
        }

        let outcome = await terminateTargets(
            pid: port.pid,
            rootPID: tracked?.pid ?? port.rootPID,
            pgid: tracked?.pgid ?? port.pgid,
            port: port.port,
            gracePeriod: gracePeriod
        )
        if let tracked, var latest = processesByID[tracked.id], latest.state == .stopping {
            latest.state = .exited
            processesByID[tracked.id] = latest
            notifyChange()
        }
        return outcome
    }

    @discardableResult
    public func terminateTargets(
        pid: Int32,
        rootPID: Int32? = nil,
        pgid: Int32,
        port: UInt16?,
        gracePeriod: TimeInterval = ProcessSupervisor.defaultGracePeriod
    ) async -> TerminationOutcome {
        let selfPID = getpid()
        let selfPGID = getpgrp()

        // Only signal the whole process group when the target owns that group (leader is pid/rootPID,
        // or the original leader already exited) so we never kill a shared IDE/shell process group.
        let isOwnedProcessGroup = (pgid == pid || pgid == rootPID || devbar_pid_is_alive(pgid) == 0)
        let safePGID: Int32? = (pgid > 1 && pgid != selfPGID && pgid != selfPID && isOwnedProcessGroup) ? pgid : nil
        var directPIDs = Set<Int32>()
        if pid > 1 && pid != selfPID { directPIDs.insert(pid) }
        if let rootPID, rootPID > 1 && rootPID != selfPID { directPIDs.insert(rootPID) }
        for seed in Array(directPIDs) {
            for descendant in Self.collectDescendantPIDs(of: seed, excluding: selfPID) {
                directPIDs.insert(descendant)
            }
        }

        sendSignal(SIGTERM, safePGID: safePGID, directPIDs: directPIDs)

        let deadline = Date().addingTimeInterval(max(0.05, gracePeriod))
        while Date() < deadline {
            reapChildIfAny(pids: directPIDs, pgid: safePGID)
            if !anyTargetAlive(safePGID: safePGID, directPIDs: directPIDs, port: port) {
                return TerminationOutcome(escalatedToSIGKILL: false, portReleased: true)
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        // Escalate to SIGKILL on process group, direct PIDs, any newly spawned descendants, and any remaining socket-owning PID
        for seed in Array(directPIDs) {
            for descendant in Self.collectDescendantPIDs(of: seed, excluding: selfPID) {
                directPIDs.insert(descendant)
            }
        }
        if let port {
            for listener in portProbe.scanListeners() where listener.port == port {
                if listener.process.pid > 1 && listener.process.pid != selfPID {
                    directPIDs.insert(listener.process.pid)
                }
            }
        }
        sendSignal(SIGKILL, safePGID: safePGID, directPIDs: directPIDs)

        let killDeadline = Date().addingTimeInterval(0.75)
        while Date() < killDeadline {
            reapChildIfAny(pids: directPIDs, pgid: safePGID)
            if !anyTargetAlive(safePGID: safePGID, directPIDs: directPIDs, port: port) {
                return TerminationOutcome(escalatedToSIGKILL: true, portReleased: true)
            }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }

        let released = !isPortBound(port)
        return TerminationOutcome(escalatedToSIGKILL: true, portReleased: released)
    }

    @discardableResult
    public func restart(
        port: ListeningPort,
        commandOverride: String? = nil,
        gracePeriod: TimeInterval = ProcessSupervisor.defaultGracePeriod
    ) async throws -> SupervisedProcess {
        let command = (commandOverride ?? port.rootCommand ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else {
            throw SupervisorError.missingCommand
        }

        let cwd = port.rootWorkingDirectory ?? port.workingDirectory ?? NSHomeDirectory()
        _ = await terminate(port: port, gracePeriod: gracePeriod)

        return try launchSupervised(
            command: command,
            workingDirectory: cwd,
            port: port.port
        )
    }

    @discardableResult
    public func launchSupervised(
        command: String,
        workingDirectory: String,
        port: UInt16? = nil,
        logCapacity: Int = SupervisedProcess.defaultLogCapacity
    ) throws -> SupervisedProcess {
        let trimmedCmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCmd.isEmpty else {
            throw SupervisorError.missingCommand
        }

        let normalizedCwd = CanonicalPath.resolve(workingDirectory)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: normalizedCwd, isDirectory: &isDir), isDir.boolValue else {
            throw SupervisorError.invalidWorkingDirectory(normalizedCwd)
        }

        let shellPath = resolveLoginShell()
        let effectiveShellCmd: String
        if let binDir = ProcessTreeResolver.leadingToolchainBinDirectory(in: trimmedCmd) {
            let escapedBin = binDir
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "$", with: "\\$")
                .replacingOccurrences(of: "`", with: "\\`")
            effectiveShellCmd = "export PATH=\"\(escapedBin):$PATH\"; \(trimmedCmd)"
        } else {
            effectiveShellCmd = trimmedCmd
        }
        let stdoutOnly = ProcessTreeResolver.usesNodeStdout(trimmedCmd)
        // Login scripts run before the command. Keep their output off the app pipe.
        let deferCapture = stdoutOnly && ["sh", "zsh", "bash", "dash", "ksh"].contains((shellPath as NSString).lastPathComponent)
        let shellCommand = deferCapture ? "exec 1>&3 3>&-; \(effectiveShellCmd)" : effectiveShellCmd
        let outputPipe = Pipe()
        let writeFD = outputPipe.fileHandleForWriting.fileDescriptor

        var spawnedPID: Int32 = 0
        let spawnRC = shellPath.withCString { shellCStr in
            shellFlag.withCString { flagCStr in
                shellCommand.withCString { cmdCStr in
                    normalizedCwd.withCString { cwdCStr in
                        devbar_spawn_session_command(
                            shellCStr,
                            flagCStr,
                            cmdCStr,
                            cwdCStr,
                            writeFD,
                            stdoutOnly ? 1 : 0,
                            deferCapture ? 3 : STDOUT_FILENO,
                            &spawnedPID
                        )
                    }
                }
            }
        }

        // Close parent's write end immediately so EOF triggers cleanly when child exits
        try? outputPipe.fileHandleForWriting.close()

        guard spawnRC == 0, spawnedPID > 0 else {
            try? outputPipe.fileHandleForReading.close()
            throw SupervisorError.spawnFailed(trimmedCmd)
        }

        let entryID = "\(normalizedCwd):\(port.map(String.init) ?? UUID().uuidString)"
        if let existing = readPipesByID.removeValue(forKey: entryID) {
            existing.pipe.fileHandleForReading.readabilityHandler = nil
            try? existing.pipe.fileHandleForReading.close()
        }

        let supervised = SupervisedProcess(
            id: entryID,
            port: port,
            workspacePath: normalizedCwd,
            command: trimmedCmd,
            pid: spawnedPID,
            pgid: spawnedPID,
            state: .running,
            startedAt: Date(),
            logBuffer: LogRingBuffer(capacity: logCapacity)
        )

        processesByID[entryID] = supervised
        partialLinesByID[entryID] = []
        readPipesByID[entryID] = (pid: spawnedPID, pipe: outputPipe)
        notifyChange()

        attachOutputReader(entryID: entryID, pipe: outputPipe, childPID: spawnedPID)
        return supervised
    }

    public func stopAll(gracePeriod: TimeInterval = 1.0) async {
        for proc in processesByID.values where proc.state == .running || proc.state == .starting {
            if let pid = proc.pid {
                _ = await terminateTargets(
                    pid: pid,
                    rootPID: pid,
                    pgid: proc.pgid ?? pid,
                    port: proc.port,
                    gracePeriod: gracePeriod
                )
            }
        }
    }

    private func attachOutputReader(entryID: String, pipe: Pipe, childPID: Int32) {
        let handle = pipe.fileHandleForReading
        handle.readabilityHandler = { [weak self] readableHandle in
            // Keep at most one chunk in flight. Re-arm only after the service
            // acknowledges it so a later read (or EOF) cannot overtake it.
            readableHandle.readabilityHandler = nil
            Task { await self?.readOutput(entryID: entryID, childPID: childPID) }
        }
    }

    private func readOutput(entryID: String, childPID: Int32) async {
        guard let entry = readPipesByID[entryID], entry.pid == childPID else { return }
        let fd = entry.pipe.fileHandleForReading.fileDescriptor
        var buffer = [UInt8](repeating: 0, count: 65_536)
        var count: Int
        repeat {
            count = Darwin.read(fd, &buffer, buffer.count)
        } while count < 0 && errno == EINTR
        if count > 0 {
            await appendStreamChunk(entryID: entryID, childPID: childPID, chunk: buffer.prefix(count))
        } else if count == 0 || (errno != EAGAIN && errno != EWOULDBLOCK) {
            if partialLinesByID[entryID]?.isEmpty == false {
                await appendStreamChunk(entryID: entryID, childPID: childPID, chunk: [10])
            }
            handleStreamEOF(entryID: entryID, childPID: childPID)
            return
        }
        guard readPipesByID[entryID]?.pid == childPID else { return }
        attachOutputReader(entryID: entryID, pipe: entry.pipe, childPID: childPID)
    }

    private func appendStreamChunk(entryID: String, childPID: Int32, chunk: ArraySlice<UInt8>) async {
        guard processesByID[entryID]?.pid == childPID else { return }
        // Split bytes before decoding so reads may safely bisect a UTF-8 scalar.
        var partial = partialLinesByID.removeValue(forKey: entryID) ?? []
        var segments: [String] = []
        var start = chunk.startIndex
        for index in chunk.indices where chunk[index] == 10 {
            var line = chunk[start..<index]
            if !partial.isEmpty {
                partial.append(contentsOf: line)
                line = partial[...]
                partial = []
            }
            if line.last == 13 { line = line.dropLast() }
            segments.append(String(decoding: line, as: UTF8.self))
            start = index + 1
        }
        partial.append(contentsOf: chunk[start...])
        partialLinesByID[entryID] = partial

        if !segments.isEmpty {
            processesByID[entryID]?.logBuffer.appendContents(of: segments)
            guard let startTime = processesByID[entryID]?.startedAt,
                  let total = processesByID[entryID]?.logBuffer.totalAppendedCount else { return }
            guard let outputHandler else { notifyChange(); return }
            // Keep live output independent of the sidebar and drawer snapshot cadence.
            if outputPublication == nil {
                outputPublication = Task {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    guard !Task.isCancelled else { return }
                    self.notifyChange()
                }
            }
            await outputHandler(entryID, startTime, segments, total)
        }
    }

    private func handleStreamEOF(entryID: String, childPID: Int32) {
        guard var proc = processesByID[entryID], proc.pid == childPID else { return }
        partialLinesByID.removeValue(forKey: entryID)
        if let entry = readPipesByID[entryID], entry.pid == childPID {
            readPipesByID.removeValue(forKey: entryID)
            entry.pipe.fileHandleForReading.readabilityHandler = nil
            try? entry.pipe.fileHandleForReading.close()
        }

        var rawStatus: Int32 = 0
        var waited = waitpid(childPID, &rawStatus, WNOHANG)
        if waited == 0 {
            usleep(20_000)
            waited = waitpid(childPID, &rawStatus, WNOHANG)
        }

        let code: Int32
        if waited == childPID {
            // Decode WEXITSTATUS / WTERMSIG macros manually in Swift
            let low7 = rawStatus & 0x7f
            if low7 == 0 {
                code = (rawStatus >> 8) & 0xff
            } else {
                code = 128 + low7
            }
        } else {
            code = 0
        }

        proc.exitCode = code
        proc.state = (code == 0 || proc.state == .stopping) ? .exited : .failed
        processesByID[entryID] = proc
        notifyChange()
    }

    private func resolveLoginShell() -> String {
        if let override = shellPathOverride, FileManager.default.isExecutableFile(atPath: override) {
            return override
        }
        if let envShell = ProcessInfo.processInfo.environment["SHELL"],
           FileManager.default.isExecutableFile(atPath: envShell) {
            return envShell
        }
        return "/bin/zsh"
    }

    private func sendSignal(_ sig: Int32, safePGID: Int32?, directPIDs: Set<Int32>) {
        let selfPID = getpid()
        if let pgid = safePGID {
            devbar_signal_pgrp(pgid, sig, selfPID)
        }
        for targetPID in directPIDs {
            _ = kill(targetPID, sig)
        }
    }

    private func reapChildIfAny(pids: Set<Int32>, pgid: Int32?) {
        var status: Int32 = 0
        for pid in pids {
            _ = waitpid(pid, &status, WNOHANG)
        }
        if let pgid {
            _ = waitpid(-pgid, &status, WNOHANG)
        }
    }

    private func anyTargetAlive(safePGID: Int32?, directPIDs: Set<Int32>, port: UInt16?) -> Bool {
        if let pgid = safePGID, devbar_pgrp_has_alive(pgid) != 0 {
            return true
        }
        for pid in directPIDs {
            if devbar_pid_is_alive(pid) != 0 {
                return true
            }
        }
        if isPortBound(port) {
            return true
        }
        return false
    }

    private func isPortBound(_ port: UInt16?) -> Bool {
        guard let port else { return false }
        return portProbe.scanListeners().contains { $0.port == port }
    }

    private static func collectDescendantPIDs(of rootPID: Int32, excluding selfPID: Int32) -> [Int32] {
        guard rootPID > 1 else { return [] }
        var buffer = [Int32](repeating: 0, count: 256)
        let count = devbar_collect_descendants(rootPID, &buffer, Int32(buffer.count))
        guard count > 0 else { return [] }
        return buffer.prefix(Int(count)).filter { $0 > 1 && $0 != selfPID }
    }

    private func notifyChange() {
        outputPublication?.cancel()
        outputPublication = nil
        guard let onChangeHandler else { return }
        onChangeHandler(allSupervisedProcesses())
    }
}
