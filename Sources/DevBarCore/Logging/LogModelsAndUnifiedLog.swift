import os
import Foundation

public enum LogSourceKind: Equatable, Hashable, Codable, Sendable {
    case unifiedLog
    case file(path: String)
    case supervised
    case docker

    public var displayName: String {
        switch self {
        case .unifiedLog:
            return "Unified Log"
        case let .file(path):
            let name = URL(fileURLWithPath: path).lastPathComponent
            return name.isEmpty ? "File" : "File: \(name)"
        case .supervised:
            return "Supervised"
        case .docker:
            return "Docker"
        }
    }

    public var shortBadgeLabel: String {
        switch self {
        case .unifiedLog:
            return "os_log"
        case let .file(path):
            let name = URL(fileURLWithPath: path).lastPathComponent
            return name.isEmpty ? "file" : name
        case .supervised:
            return "stdout"
        case .docker:
            return "docker"
        }
    }
}

public enum LogSeverity: Int, Comparable, CaseIterable, Codable, Hashable, Sendable {
    case debug = 0
    case info = 1
    case `default` = 2
    case error = 3
    case fault = 4

    public static func < (lhs: LogSeverity, rhs: LogSeverity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var displayName: String {
        switch self {
        case .debug: return "Debug"
        case .info: return "Info"
        case .default: return "Default"
        case .error: return "Error"
        case .fault: return "Fault"
        }
    }

    public init?(unifiedMessageType: String) {
        switch unifiedMessageType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "debug":
            self = .debug
        case "info":
            self = .info
        case "default", "notice":
            self = .default
        case "error":
            self = .error
        case "fault":
            self = .fault
        default:
            return nil
        }
    }
}

public enum LogSearchMode: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case filter
    case find

    public var displayName: String {
        switch self {
        case .filter: return "Filter"
        case .find: return "Find"
        }
    }
}

public struct ProcessLogTargetDescriptor: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { targetID }
    public var target: ConsoleTarget?
    public var targetID: String
    public var serviceLabel: String
    public var colorIndex: Int
    public var stdoutOnly: Bool

    public init(
        target: ConsoleTarget?,
        targetID: String? = nil,
        serviceLabel: String,
        colorIndex: Int = 0,
        stdoutOnly: Bool = false
    ) {
        self.target = target
        self.targetID = targetID ?? target?.id ?? serviceLabel
        self.serviceLabel = serviceLabel
        self.colorIndex = colorIndex
        self.stdoutOnly = stdoutOnly
    }
}

public enum LogTimestampFormatter {
    public static func format(_ date: Date) -> String {
        let interval = date.timeIntervalSince1970
        let wholeSeconds = floor(interval)
        let millis = Int(((interval - wholeSeconds) * 1000.0).rounded())
        var rawTime = time_t(wholeSeconds)
        var tmValue = tm()
        localtime_r(&rawTime, &tmValue)
        var adjustedMillis = millis
        if adjustedMillis >= 1000 {
            adjustedMillis = 999
        } else if adjustedMillis < 0 {
            adjustedMillis = 0
        }
        let hour = Int(tmValue.tm_hour)
        let minute = Int(tmValue.tm_min)
        let second = Int(tmValue.tm_sec)
        let zero: UInt8 = 48
        let colon: UInt8 = 58
        let dot: UInt8 = 46
        let bytes: [UInt8] = [
            zero + UInt8((hour / 10) % 10),
            zero + UInt8(hour % 10),
            colon,
            zero + UInt8((minute / 10) % 10),
            zero + UInt8(minute % 10),
            colon,
            zero + UInt8((second / 10) % 10),
            zero + UInt8(second % 10),
            dot,
            zero + UInt8((adjustedMillis / 100) % 10),
            zero + UInt8((adjustedMillis / 10) % 10),
            zero + UInt8(adjustedMillis % 10)
        ]
        return String(decoding: bytes, as: UTF8.self)
    }
}

public struct LogEntry: Identifiable, Equatable, Hashable, Sendable {
    public var id: UInt64 { sequence }
    public let sequence: UInt64
    public var timestamp: Date
    public let formattedTimestamp: String
    public var source: LogSourceKind
    public var severity: LogSeverity
    public var subsystem: String?
    public var category: String?
    public var message: String
    public var targetID: String?
    public var serviceLabel: String?
    public var serviceColorIndex: Int?

    public init(
        sequence: UInt64,
        timestamp: Date = Date(),
        formattedTimestamp: String? = nil,
        source: LogSourceKind,
        severity: LogSeverity = .default,
        subsystem: String? = nil,
        category: String? = nil,
        message: String,
        targetID: String? = nil,
        serviceLabel: String? = nil,
        serviceColorIndex: Int? = nil
    ) {
        self.sequence = sequence
        self.timestamp = timestamp
        self.formattedTimestamp = formattedTimestamp ?? LogTimestampFormatter.format(timestamp)
        self.source = source
        self.severity = severity
        self.subsystem = subsystem
        self.category = category
        self.message = ANSISanitizer.strip(message)
        self.targetID = targetID
        self.serviceLabel = serviceLabel
        self.serviceColorIndex = serviceColorIndex
    }
}

public enum ANSISanitizer {
    public static func strip(_ input: String) -> String {
        var text = input
        // ESC and CR are single-byte ASCII. Copy complete runs of ordinary
        // UTF-8 verbatim instead of appending every scalar individually.
        return text.withUTF8 { bytes in
            guard let first = bytes.firstIndex(where: { $0 == 0x1B || $0 == 0x0D }) else { return input }
            var output: [UInt8] = []
            output.reserveCapacity(bytes.count)
            var start = 0
            var i = first
            while i < bytes.count {
                let byte = bytes[i]
                guard byte == 0x1B || byte == 0x0D else { i += 1; continue }
                output.append(contentsOf: bytes[start..<i])
                i += 1
                if byte == 0x1B && i < bytes.count {
                    switch bytes[i] {
                    case 0x5B: // CSI
                        i += 1
                        while i < bytes.count && (0x30...0x3F).contains(bytes[i]) { i += 1 }
                        while i < bytes.count && (0x20...0x2F).contains(bytes[i]) { i += 1 }
                        if i < bytes.count && (0x40...0x7E).contains(bytes[i]) { i += 1 }
                    case 0x5D: // OSC, terminated by BEL or ESC followed by backslash.
                        i += 1
                        while i < bytes.count {
                            let value = bytes[i]
                            i += 1
                            if value == 0x07 { break }
                            if value == 0x1B && i < bytes.count && bytes[i] == 0x5C {
                                i += 1
                                break
                            }
                        }
                    case 0x28...0x2B:
                        // Character set selection consumes one Unicode scalar.
                        i += 1
                        if i < bytes.count {
                            i += 1
                            while i < bytes.count && bytes[i] & 0xC0 == 0x80 { i += 1 }
                        }
                    case 0x40...0x5F:
                        i += 1
                    default:
                        break
                    }
                }
                start = i
            }
            output.append(contentsOf: bytes[start...])
            return String(decoding: output, as: UTF8.self)
        }
    }
}

public struct UnifiedLogEntryPayload: Equatable, Sendable {
    public var timestamp: Date
    public var severity: LogSeverity
    public var subsystem: String?
    public var category: String?
    public var message: String

    public init(
        timestamp: Date,
        severity: LogSeverity,
        subsystem: String? = nil,
        category: String? = nil,
        message: String
    ) {
        self.timestamp = timestamp
        self.severity = severity
        self.subsystem = subsystem
        self.category = category
        self.message = ANSISanitizer.strip(message)
    }
}

public enum UnifiedLogStreamEvent: Equatable, Sendable {
    case entry(UnifiedLogEntryPayload)
    case status(String)
}

public extension UnifiedLogStreaming {
    func consumeLive(pid: Int32, receive: @escaping @Sendable ([UnifiedLogStreamEvent]) async -> Void) async {
        for await event in streamLiveEntries(pid: pid) {
            if Task.isCancelled { break }
            await receive([event])
        }
    }
}

public protocol UnifiedLogStreaming: Sendable {
    func consumeLive(pid: Int32, receive: @escaping @Sendable ([UnifiedLogStreamEvent]) async -> Void) async
    func fetchRecentEntries(pid: Int32, lastWindow: String) async -> (entries: [UnifiedLogEntryPayload], statusNote: String?)
    func streamLiveEntries(pid: Int32) -> AsyncStream<UnifiedLogStreamEvent>
}

public enum UnifiedLogNDJSONParser {
    private struct RawEvent: Decodable {
        var timestamp: String?
        var messageType: String?
        var eventMessage: String?
        var subsystem: String?
        var category: String?
        var eventType: String?
    }

    private final class TimestampParser: @unchecked Sendable {
        static let shared = TimestampParser()
        private let lock = NSLock()
        private let microFormatter: DateFormatter
        private let secFormatter: DateFormatter
        private let isoFormatter: ISO8601DateFormatter

        private init() {
            let micro = DateFormatter()
            micro.locale = Locale(identifier: "en_US_POSIX")
            micro.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
            self.microFormatter = micro

            let sec = DateFormatter()
            sec.locale = Locale(identifier: "en_US_POSIX")
            sec.dateFormat = "yyyy-MM-dd HH:mm:ssZ"
            self.secFormatter = sec

            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            self.isoFormatter = iso
        }

        func parse(_ raw: String?) -> Date {
            guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return Date()
            }
            lock.lock()
            defer { lock.unlock() }
            if let d = microFormatter.date(from: raw) {
                return d
            }
            if let d = secFormatter.date(from: raw) {
                return d
            }
            if let d = isoFormatter.date(from: raw) {
                return d
            }
            return Date()
        }
    }

    public static func parseLine(_ line: String) -> UnifiedLogEntryPayload? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8) else {
            return nil
        }
        guard let raw = try? JSONDecoder().decode(RawEvent.self, from: data) else {
            return nil
        }
        guard let rawMessage = raw.eventMessage else {
            return nil
        }
        let cleanedMessage = ANSISanitizer.strip(rawMessage)
            .trimmingCharacters(in: .newlines)
        guard !cleanedMessage.isEmpty else {
            return nil
        }

        let severity = raw.messageType.flatMap(LogSeverity.init(unifiedMessageType:)) ?? .default
        let subsystem = normalizeOptional(raw.subsystem)
        let category = normalizeOptional(raw.category)
        let timestamp = TimestampParser.shared.parse(raw.timestamp)

        return UnifiedLogEntryPayload(
            timestamp: timestamp,
            severity: severity,
            subsystem: subsystem,
            category: category,
            message: cleanedMessage
        )
    }

    public static func parseLines(_ output: String) -> [UnifiedLogEntryPayload] {
        output
            .components(separatedBy: .newlines)
            .compactMap(parseLine)
    }

    private static func normalizeOptional(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

public struct SystemUnifiedLogStreamer: UnifiedLogStreaming {
    public let logExecutablePath: String

    public init(logExecutablePath: String = "/usr/bin/log") {
        self.logExecutablePath = logExecutablePath
    }

    public func fetchRecentEntries(
        pid: Int32,
        lastWindow: String = "2m"
    ) async -> (entries: [UnifiedLogEntryPayload], statusNote: String?) {
        guard pid > 0 else {
            return ([], "Invalid process ID.")
        }
        guard FileManager.default.isExecutableFile(atPath: logExecutablePath) else {
            return ([], "Unified Log tool unavailable at \(logExecutablePath).")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: logExecutablePath)
        process.arguments = ["show", "--predicate", "processID == \(pid)", "--last", lastWindow,
                             "--info", "--debug", "--style", "ndjson"]
        let history = OSAllocatedUnfairLock(initialState: LogPages<UnifiedLogEntryPayload>())
        do {
            try await LogPipe.run(process, stdout: { lines in
                let batch = lines.compactMap(UnifiedLogNDJSONParser.parseLine)
                history.withLock { pages in
                    for entry in batch { pages.append(entry) }
                    pages.trim(to: ProcessLogService.multiTargetMaxEntries)
                }
            }, stderr: { _ in })
        } catch {
            return ([], "Unified Log access unavailable (\(error.localizedDescription)).")
        }
        let entries = history.withLock { Array($0) }
        return (entries, entries.isEmpty ? "No recent Unified Log entries recorded for PID \(pid)." : nil)
    }

    public func consumeLive(pid: Int32, receive: @escaping @Sendable ([UnifiedLogStreamEvent]) async -> Void) async {
        guard pid > 0 else { return await receive([.status("Invalid process ID.")]) }
        guard FileManager.default.isExecutableFile(atPath: logExecutablePath) else {
            return await receive([.status("Unified Log tool unavailable at \(logExecutablePath).")])
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: logExecutablePath)
        process.arguments = ["stream", "--predicate", "processID == \(pid)", "--level", "debug", "--style", "ndjson"]
        do {
            try await LogPipe.run(process, stdout: { lines in
                let events = lines.compactMap { UnifiedLogNDJSONParser.parseLine($0).map(UnifiedLogStreamEvent.entry) }
                if !events.isEmpty { await receive(events) }
            }, stderr: { _ in })
        } catch {
            if !Task.isCancelled {
                await receive([.status("Unified Log stream unavailable (\(error.localizedDescription)).")])
            }
        }
    }

    public func streamLiveEntries(pid: Int32) -> AsyncStream<UnifiedLogStreamEvent> {
        AsyncStream { continuation in
            let task = Task {
                await consumeLive(pid: pid) { events in
                    for event in events { continuation.yield(event) }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
