import CProcSupport
import Foundation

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
        totalCPUNanoseconds: UInt64 = 0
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

public protocol PortProbing: Sendable {
    func scanListeners() -> [RawPortSample]
    func inspectProcess(pid: Int32) -> RawProcessInfo?
}

public final class PortProbe: PortProbing, @unchecked Sendable {
    private struct CPUSample {
        var cpuNanoseconds: UInt64
        var wallNanoseconds: UInt64
    }

    private let lock = NSLock()
    private var previousCPUSamples: [Int32: CPUSample] = [:]

    public init() {}

    public func scanListeners() -> [RawPortSample] {
        let estimatedCount = max(devbar_list_pids(nil, 0), 512) + 256
        var pidBuffer = [Int32](repeating: 0, count: Int(estimatedCount))
        let pidCount = devbar_list_pids(&pidBuffer, Int32(pidBuffer.count))
        guard pidCount > 0 else {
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

        for idx in 0..<Int(pidCount) {
            let pid = pidBuffer[idx]
            guard pid > 0 else { continue }

            let listenerCount = devbar_pid_tcp_listeners(pid, &rawListenerBuf, Int32(rawListenerBuf.count))
            guard listenerCount > 0 else { continue }

            guard let procInfo = Self.readProcessInfo(pid: pid) else {
                continue
            }

            activePIDs.insert(pid)
            let cpuPercent: Double
            if let prev = previousCPUSamples[pid],
               nowWallNs > prev.wallNanoseconds,
               procInfo.totalCPUNanoseconds >= prev.cpuNanoseconds {
                let deltaCPU = Double(procInfo.totalCPUNanoseconds - prev.cpuNanoseconds)
                let deltaWall = Double(nowWallNs - prev.wallNanoseconds)
                cpuPercent = min(max((deltaCPU / deltaWall) * 100.0, 0.0), 1600.0)
            } else {
                cpuPercent = 0.0
            }
            previousCPUSamples[pid] = CPUSample(
                cpuNanoseconds: procInfo.totalCPUNanoseconds,
                wallNanoseconds: nowWallNs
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

    public func inspectProcess(pid: Int32) -> RawProcessInfo? {
        Self.readProcessInfo(pid: pid)
    }

    public static func readProcessInfo(pid: Int32) -> RawProcessInfo? {
        var raw = devbar_proc_snapshot_t()
        guard devbar_pid_snapshot(pid, &raw) == 0 else {
            return nil
        }

        let name = withUnsafePointer(to: &raw.name) {
            $0.withMemoryRebound(to: CChar.self, capacity: 256) {
                String(cString: $0)
            }
        }
        let execPath = withUnsafePointer(to: &raw.path) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1024) {
                let str = String(cString: $0)
                return str.isEmpty ? nil : str
            }
        }
        let cwd = withUnsafePointer(to: &raw.cwd) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1024) {
                let str = String(cString: $0)
                return str.isEmpty ? nil : CanonicalPath.resolve(str)
            }
        }

        var cmdBuf = [CChar](repeating: 0, count: 8192)
        let cmdLine: String?
        if devbar_pid_cmdline(pid, &cmdBuf, Int32(cmdBuf.count)) == 0 {
            let decoded = cmdBuf.withUnsafeBufferPointer { buf -> String in
                guard let base = buf.baseAddress else { return "" }
                return String(cString: base)
            }
            let str = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            cmdLine = str.isEmpty ? nil : str
        } else {
            cmdLine = nil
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
            totalCPUNanoseconds: raw.total_cpu_ns
        )
    }
}
