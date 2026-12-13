import CProcSupport
import Darwin
import Foundation

public struct RunnerEnvironment: Equatable, Sendable {
    public var lifecycleEvent: String?
    public var userAgent: String?
    public var execPath: String?
    public var packageJSONPath: String?

    public init(
        lifecycleEvent: String? = nil,
        userAgent: String? = nil,
        execPath: String? = nil,
        packageJSONPath: String? = nil
    ) {
        self.lifecycleEvent = lifecycleEvent
        self.userAgent = userAgent
        self.execPath = execPath
        self.packageJSONPath = packageJSONPath
    }
}

public struct RawProcessInfo: Equatable, Sendable {
    public var pid: Int32
    public var ppid: Int32
    public var pgid: Int32
    public var uid: UInt32
    public var name: String
    public var executablePath: String?
    public var workingDirectory: String?
    public var commandLine: String?
    public var memoryBytes: UInt64
    public var totalCPUNanoseconds: UInt64
    public var startTimeMicros: UInt64?
    public var runnerEnvironment: RunnerEnvironment?

    public init(
        pid: Int32,
        ppid: Int32,
        pgid: Int32,
        uid: UInt32,
        name: String,
        executablePath: String? = nil,
        workingDirectory: String? = nil,
        commandLine: String? = nil,
        memoryBytes: UInt64 = 0,
        totalCPUNanoseconds: UInt64 = 0,
        startTimeMicros: UInt64? = nil,
        runnerEnvironment: RunnerEnvironment? = nil
    ) {
        self.pid = pid
        self.ppid = ppid
        self.pgid = pgid
        self.uid = uid
        self.name = name
        self.executablePath = executablePath
        self.workingDirectory = workingDirectory
        self.commandLine = commandLine
        self.memoryBytes = memoryBytes
        self.totalCPUNanoseconds = totalCPUNanoseconds
        self.startTimeMicros = startTimeMicros
        self.runnerEnvironment = runnerEnvironment
    }
}

public struct RawPortSample: Equatable, Sendable {
    public var port: UInt16
    public var isIPv6: Bool
    public var process: RawProcessInfo
    public var cpuPercent: Double

    public init(
        port: UInt16,
        isIPv6: Bool = false,
        process: RawProcessInfo,
        cpuPercent: Double = 0
    ) {
        self.port = port
        self.isIPv6 = isIPv6
        self.process = process
        self.cpuPercent = cpuPercent
    }
}

public struct RawProcessSample: Equatable, Sendable {
    public var process: RawProcessInfo
    public var cpuPercent: Double

    public init(process: RawProcessInfo, cpuPercent: Double = 0) {
        self.process = process
        self.cpuPercent = cpuPercent
    }
}

public protocol PortProbing: Sendable {
    func scanListeners() -> [RawPortSample]
    func inspectProcess(pid: Int32) -> RawProcessInfo?
    func scanAllProcesses() -> [RawProcessSample]
    func inspectOpenFiles(pid: Int32) -> [ProcessOpenFile]
}

public extension PortProbing {
    func scanAllProcesses() -> [RawProcessSample] {
        []
    }

    func inspectOpenFiles(pid: Int32) -> [ProcessOpenFile] {
        []
    }
}

public final class PortProbe: PortProbing, @unchecked Sendable {
    private struct CPUSample {
        var cpuNanoseconds: UInt64
        var wallNanoseconds: UInt64
    }

    private let lock = NSLock()
    private var previousCPUSamples: [Int32: CPUSample] = [:]
    private var previousAllProcessCPUSamples: [Int32: CPUSample] = [:]

    public init() {}

    public func scanListeners() -> [RawPortSample] {
        let pids = Self.listAllPIDs()
        guard !pids.isEmpty else {
            return []
        }

        let nowWallNs = DispatchTime.now().uptimeNanoseconds
        var samples: [RawPortSample] = []
        var activePIDs = Set<Int32>()
        var rawListenerBuf = [devbar_tcp_listener_t](
            repeating: devbar_tcp_listener_t(pid: 0, port: 0, is_ipv6: 0),
            count: 128
        )

        lock.lock()
        defer { lock.unlock() }

        for pid in pids {
            let listenerCount = devbar_pid_tcp_listeners(pid, &rawListenerBuf, Int32(rawListenerBuf.count))
            guard listenerCount > 0 else { continue }

            guard let procInfo = Self.readProcessInfo(pid: pid) else {
                continue
            }

            activePIDs.insert(pid)
            let cpuPercent = Self.computeCPUPercent(
                pid: pid,
                totalCPUNanoseconds: procInfo.totalCPUNanoseconds,
                nowWallNs: nowWallNs,
                samplesByPID: &previousCPUSamples
            )

            for lIdx in 0..<Int(listenerCount) {
                let item = rawListenerBuf[lIdx]
                samples.append(
                    RawPortSample(
                        port: item.port,
                        isIPv6: item.is_ipv6 != 0,
                        process: procInfo,
                        cpuPercent: cpuPercent
                    )
                )
            }
        }

        previousCPUSamples = previousCPUSamples.filter { activePIDs.contains($0.key) }

        return samples.sorted {
            if $0.port == $1.port {
                return $0.process.pid < $1.process.pid
            }
            return $0.port < $1.port
        }
    }

    public func scanAllProcesses() -> [RawProcessSample] {
        let pids = Self.listAllPIDs()
        guard !pids.isEmpty else {
            return []
        }

        let nowWallNs = DispatchTime.now().uptimeNanoseconds
        var samples: [RawProcessSample] = []
        samples.reserveCapacity(pids.count)
        var activePIDs = Set<Int32>()

        lock.lock()
        defer { lock.unlock() }

        for pid in pids {
            guard activePIDs.insert(pid).inserted else { continue }
            guard let procInfo = Self.readProcessInfo(pid: pid) else {
                continue
            }

            let cpuPercent = Self.computeCPUPercent(
                pid: pid,
                totalCPUNanoseconds: procInfo.totalCPUNanoseconds,
                nowWallNs: nowWallNs,
                samplesByPID: &previousAllProcessCPUSamples
            )

            samples.append(RawProcessSample(process: procInfo, cpuPercent: cpuPercent))
        }

        previousAllProcessCPUSamples = previousAllProcessCPUSamples.filter { activePIDs.contains($0.key) }

        return samples.sorted { $0.process.pid < $1.process.pid }
    }

    public func inspectOpenFiles(pid: Int32) -> [ProcessOpenFile] {
        guard pid > 0 else { return [] }

        var capacity = 512
        var rawEntries = [devbar_fd_vnode_t](repeating: devbar_fd_vnode_t(), count: capacity)
        var count = Int(devbar_pid_open_vnodes(pid, &rawEntries, Int32(capacity)))
        if count >= capacity {
            capacity = 2048
            rawEntries = [devbar_fd_vnode_t](repeating: devbar_fd_vnode_t(), count: capacity)
            count = Int(devbar_pid_open_vnodes(pid, &rawEntries, Int32(capacity)))
        }
        guard count > 0 else { return [] }

        var files: [ProcessOpenFile] = []
        files.reserveCapacity(count)

        for idx in 0..<min(count, rawEntries.count) {
            var entry = rawEntries[idx]
            let path = withUnsafePointer(to: &entry.path) {
                $0.withMemoryRebound(to: CChar.self, capacity: 1024) {
                    String(cString: $0)
                }
            }

            let kind: ProcessOpenFile.Kind
            switch entry.fd_type {
            case 1: // PROX_FDTYPE_VNODE
                let fileType = entry.st_mode & UInt16(S_IFMT)
                if fileType == UInt16(S_IFREG) {
                    kind = .regularFile
                } else if fileType == UInt16(S_IFCHR) {
                    kind = .characterDevice
                } else {
                    kind = .other
                }
            case 2: // PROX_FDTYPE_SOCKET
                kind = .socket
            case 6: // PROX_FDTYPE_PIPE
                kind = .pipe
            default:
                kind = .other
            }

            files.append(
                ProcessOpenFile(
                    fd: entry.fd,
                    kind: kind,
                    path: path,
                    openFlags: entry.open_flags,
                    stMode: entry.st_mode
                )
            )
        }

        return files
    }

    public func inspectProcess(pid: Int32) -> RawProcessInfo? {
        Self.readProcessInfo(pid: pid)
    }

    private static func listAllPIDs() -> [Int32] {
        let estimatedCount = max(devbar_list_pids(nil, 0), 512) + 256
        var pidBuffer = [Int32](repeating: 0, count: Int(estimatedCount))
        let pidCount = devbar_list_pids(&pidBuffer, Int32(pidBuffer.count))
        guard pidCount > 0 else { return [] }
        return Array(pidBuffer.prefix(Int(pidCount))).filter { $0 > 0 }
    }

    private static func computeCPUPercent(
        pid: Int32,
        totalCPUNanoseconds: UInt64,
        nowWallNs: UInt64,
        samplesByPID: inout [Int32: CPUSample]
    ) -> Double {
        let cpuPercent: Double
        if let prev = samplesByPID[pid],
           nowWallNs > prev.wallNanoseconds,
           totalCPUNanoseconds >= prev.cpuNanoseconds {
            let deltaCPU = Double(totalCPUNanoseconds - prev.cpuNanoseconds)
            let deltaWall = Double(nowWallNs - prev.wallNanoseconds)
            cpuPercent = min(max((deltaCPU / deltaWall) * 100.0, 0.0), 1600.0)
        } else {
            cpuPercent = 0.0
        }
        samplesByPID[pid] = CPUSample(
            cpuNanoseconds: totalCPUNanoseconds,
            wallNanoseconds: nowWallNs
        )
        return cpuPercent
    }

    private static func decodeCString<T>(_ tuple: inout T, capacity: Int) -> String? {
        withUnsafePointer(to: &tuple) {
            $0.withMemoryRebound(to: CChar.self, capacity: capacity) {
                let str = String(cString: $0)
                return str.isEmpty ? nil : str
            }
        }
    }

    public static func readProcessInfo(pid: Int32) -> RawProcessInfo? {
        var raw = devbar_proc_snapshot_t()
        guard devbar_pid_snapshot(pid, &raw) == 0 else {
            return nil
        }

        let name = decodeCString(&raw.name, capacity: 256) ?? ""
        let execPath = decodeCString(&raw.path, capacity: 1024)
        let cwd = decodeCString(&raw.cwd, capacity: 1024).map { CanonicalPath.resolve($0) }

        var cmdBuf = [CChar](repeating: 0, count: 8192)
        var rawEnv = devbar_runner_env_t()
        let cmdLine: String?
        let runnerEnvironment: RunnerEnvironment?
        if devbar_pid_cmdline_and_env(pid, &cmdBuf, Int32(cmdBuf.count), &rawEnv) == 0 {
            let decoded = cmdBuf.withUnsafeBufferPointer { buf -> String in
                guard let base = buf.baseAddress else { return "" }
                return String(cString: base)
            }
            let str = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            cmdLine = str.isEmpty ? nil : str

            let lifecycleEvent = decodeCString(&rawEnv.npm_lifecycle_event, capacity: 256)
            let userAgent = decodeCString(&rawEnv.npm_config_user_agent, capacity: 256)
            let envExecPath = decodeCString(&rawEnv.npm_execpath, capacity: 1024)
            let packageJSONPath = decodeCString(&rawEnv.npm_package_json, capacity: 1024)
                .map { CanonicalPath.resolve($0) }
            if lifecycleEvent != nil || userAgent != nil || envExecPath != nil || packageJSONPath != nil {
                runnerEnvironment = RunnerEnvironment(
                    lifecycleEvent: lifecycleEvent,
                    userAgent: userAgent,
                    execPath: envExecPath,
                    packageJSONPath: packageJSONPath
                )
            } else {
                runnerEnvironment = nil
            }
        } else {
            cmdLine = nil
            runnerEnvironment = nil
        }

        let fallbackName = execPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "pid-\(pid)"

        return RawProcessInfo(
            pid: raw.pid,
            ppid: raw.ppid,
            pgid: raw.pgid,
            uid: raw.uid,
            name: name.isEmpty ? fallbackName : name,
            executablePath: execPath,
            workingDirectory: cwd,
            commandLine: cmdLine,
            memoryBytes: raw.resident_bytes,
            totalCPUNanoseconds: raw.total_cpu_ns,
            startTimeMicros: raw.start_time_usec > 0 ? raw.start_time_usec : nil,
            runnerEnvironment: runnerEnvironment
        )
    }
}
