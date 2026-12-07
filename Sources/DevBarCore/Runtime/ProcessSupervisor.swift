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
    private var partialLinesByID: [String: String] = [:]
    private var readPipesByID: [String: Pipe] = [:]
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
            if let normalizedCmd, PortHistoryItem.normalizeCommand(proc.command) == normalizedCmd {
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
        if let tracked = supervisedProcess(forPort: port.port, workspacePath: port.rootWorkingDirectory ?? port.workingDirectory) {
            var updated = tracked
            updated.state = .stopping
            processesByID[tracked.id] = updated
            notifyChange()
        }

        return await terminateTargets(
            pid: port.pid,
            rootPID: port.rootPID,
            pgid: port.pgid,
            port: port.port,
            gracePeriod: gracePeriod
        )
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

        let safePGID: Int32? = (pgid > 1 && pgid != selfPGID && pgid != selfPID) ? pgid : nil
        var directPIDs = Set<Int32>()
        if pid > 1 && pid != selfPID { directPIDs.insert(pid) }
        if let rootPID, rootPID > 1 && rootPID != selfPID { directPIDs.insert(rootPID) }

        sendSignal(SIGTERM, safePGID: safePGID, directPIDs: directPIDs)

        let deadline = Date().addingTimeInterval(max(0.05, gracePeriod))
        while Date() < deadline {
            reapChildIfAny(pids: directPIDs, pgid: safePGID)
            if !anyTargetAlive(safePGID: safePGID, directPIDs: directPIDs, port: port) {
                return TerminationOutcome(escalatedToSIGKILL: false, portReleased: true)
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        // Escalate to SIGKILL on process group, direct PIDs, and any remaining socket-owning PID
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
        let outputPipe = Pipe()
        let writeFD = outputPipe.fileHandleForWriting.fileDescriptor

        var spawnedPID: Int32 = 0
        let spawnRC = shellPath.withCString { shellCStr in
            shellFlag.withCString { flagCStr in
                trimmedCmd.withCString { cmdCStr in
                    normalizedCwd.withCString { cwdCStr in
                        devbar_spawn_session_command(
                            shellCStr,
                            flagCStr,
                            cmdCStr,
                            cwdCStr,
                            writeFD,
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
        if let existingPipe = readPipesByID.removeValue(forKey: entryID) {
            existingPipe.fileHandleForReading.readabilityHandler = nil
            try? existingPipe.fileHandleForReading.close()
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
        partialLinesByID[entryID] = ""
        readPipesByID[entryID] = outputPipe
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
            let data = readableHandle.availableData
            guard let self else { return }
            if data.isEmpty {
                readableHandle.readabilityHandler = nil
                Task {
                    await self.handleStreamEOF(entryID: entryID, childPID: childPID)
                }
            } else if let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                Task {
                    await self.appendStreamChunk(entryID: entryID, chunk: text)
                }
            }
        }
    }

    private func appendStreamChunk(entryID: String, chunk: String) {
        guard var proc = processesByID[entryID] else { return }
        let combined = (partialLinesByID[entryID] ?? "") + chunk
        let normalized = combined.replacingOccurrences(of: "\r\n", with: "\n")
        var segments = normalized.components(separatedBy: "\n")
        let trailing = segments.popLast() ?? ""
        partialLinesByID[entryID] = trailing

        if !segments.isEmpty {
            proc.logBuffer.appendContents(of: segments)
            processesByID[entryID] = proc
            notifyChange()
        }
    }

    private func handleStreamEOF(entryID: String, childPID: Int32) {
        guard var proc = processesByID[entryID] else { return }
        if let leftover = partialLinesByID.removeValue(forKey: entryID), !leftover.isEmpty {
            proc.logBuffer.append(leftover)
        }
        if let pipe = readPipesByID.removeValue(forKey: entryID) {
            try? pipe.fileHandleForReading.close()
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

    private func notifyChange() {
        guard let onChangeHandler else { return }
        onChangeHandler(allSupervisedProcesses())
    }
}
