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
        self.formattedTimestamp = LogTimestampFormatter.format(timestamp)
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
        let scalars = input.unicodeScalars
        var needsWork = false
        for scalar in scalars {
            if scalar.value == 0x1B || scalar.value == 0x0D {
                needsWork = true
                break
            }
        }
        guard needsWork else { return input }

        var output = String.UnicodeScalarView()
        output.reserveCapacity(scalars.count)

        var idx = scalars.startIndex
        let end = scalars.endIndex

        while idx < end {
            let scalar = scalars[idx]
            if scalar.value == 0x0D {
                // Skip CR characters (\r\n -> \n, standalone \r removed)
                idx = scalars.index(after: idx)
                continue
            }
            if scalar.value == 0x1B {
                let next = scalars.index(after: idx)
                guard next < end else {
                    idx = next
                    break
                }
                let code = scalars[next].value
                if code == 0x5B {
                    // CSI sequence: ESC [ [0-9:;<=>?]* [ -/]* [@-~]
                    var cursor = scalars.index(after: next)
                    while cursor < end && (0x30...0x3F).contains(scalars[cursor].value) {
                        cursor = scalars.index(after: cursor)
                    }
                    while cursor < end && (0x20...0x2F).contains(scalars[cursor].value) {
                        cursor = scalars.index(after: cursor)
                    }
                    if cursor < end && (0x40...0x7E).contains(scalars[cursor].value) {
                        cursor = scalars.index(after: cursor)
                    }
                    idx = cursor
                    continue
                } else if code == 0x5D {
                    // OSC sequence: ESC ] ... (BEL | ESC \)
                    var cursor = scalars.index(after: next)
                    while cursor < end {
                        let v = scalars[cursor].value
                        if v == 0x07 {
                            cursor = scalars.index(after: cursor)
                            break
                        }
                        if v == 0x1B {
                            let afterEsc = scalars.index(after: cursor)
                            if afterEsc < end && scalars[afterEsc].value == 0x5C {
                                cursor = scalars.index(after: afterEsc)
                                break
                            }
                        }
                        cursor = scalars.index(after: cursor)
                    }
                    idx = cursor
                    continue
                } else if code == 0x28 || code == 0x29 || code == 0x2A || code == 0x2B {
                    // Character set selection ESC ( B etc.
                    let after = scalars.index(after: next)
                    idx = after < end ? scalars.index(after: after) : after
                    continue
                } else if (0x40...0x5F).contains(code) {
                    idx = scalars.index(after: next)
                    continue
                } else {
                    idx = next
                    continue
                }
            }

            output.append(scalar)
            idx = scalars.index(after: idx)
        }

        return String(output)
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

public protocol UnifiedLogStreaming: Sendable {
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

        let executable = logExecutablePath
        let predicate = "processID == \(pid)"
        return await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = [
                "show",
                "--predicate", predicate,
                "--last", lastWindow,
                "--info",
                "--debug",
                "--style", "ndjson"
            ]
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            do {
                try process.run()
            } catch {
                return ([], "Unable to query Unified Logs: \(error.localizedDescription)")
            }

            let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            let stdoutText = String(data: stdoutData, encoding: .utf8) ?? ""
            let stderrText = (String(data: stderrData, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if process.terminationStatus != 0 {
                let reason = stderrText.isEmpty
                    ? "exited with status \(process.terminationStatus)"
                    : stderrText
                return ([], "Unified Log access unavailable (\(reason)).")
            }

            let entries = UnifiedLogNDJSONParser.parseLines(stdoutText)
            if entries.isEmpty {
                return ([], "No recent Unified Log entries recorded for PID \(pid).")
            }
            return (entries, nil)
        }.value
    }

    public func streamLiveEntries(pid: Int32) -> AsyncStream<UnifiedLogStreamEvent> {
        let executable = logExecutablePath
        let predicate = "processID == \(pid)"

        return AsyncStream { continuation in
            guard pid > 0 else {
                continuation.yield(.status("Invalid process ID."))
                continuation.finish()
                return
            }
            guard FileManager.default.isExecutableFile(atPath: executable) else {
                continuation.yield(.status("Unified Log tool unavailable at \(executable)."))
                continuation.finish()
                return
            }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = [
                "stream",
                "--predicate", predicate,
                "--level", "debug",
                "--style", "ndjson"
            ]

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            final class StreamBuffer: @unchecked Sendable {
                private let lock = NSLock()
                private var partialOut = ""
                private var stderrBuffer = ""

                func appendStdout(_ chunk: String) -> [String] {
                    lock.lock()
                    defer { lock.unlock() }
                    let combined = partialOut + chunk.replacingOccurrences(of: "\r\n", with: "\n")
                    var parts = combined.components(separatedBy: "\n")
                    partialOut = parts.popLast() ?? ""
                    return parts
                }

                func appendStderr(_ chunk: String) {
                    lock.lock()
                    stderrBuffer += chunk
                    lock.unlock()
                }

                func flushStdoutTrailing() -> String? {
                    lock.lock()
                    defer { lock.unlock() }
                    let trailing = partialOut
                    partialOut = ""
                    return trailing.isEmpty ? nil : trailing
                }

                func currentStderr() -> String {
                    lock.lock()
                    defer { lock.unlock() }
                    return stderrBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }

            let buffer = StreamBuffer()

            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    if let trailing = buffer.flushStdoutTrailing(),
                       let parsed = UnifiedLogNDJSONParser.parseLine(trailing) {
                        continuation.yield(.entry(parsed))
                    }
                    return
                }
                if let text = String(data: data, encoding: .utf8) {
                    for line in buffer.appendStdout(text) {
                        if let parsed = UnifiedLogNDJSONParser.parseLine(line) {
                            continuation.yield(.entry(parsed))
                        }
                    }
                }
            }

            errPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                if let text = String(data: data, encoding: .utf8) {
                    buffer.appendStderr(text)
                }
            }

            process.terminationHandler = { terminated in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil

                let remainingOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                if let text = String(data: remainingOut, encoding: .utf8), !text.isEmpty {
                    for line in buffer.appendStdout(text) {
                        if let parsed = UnifiedLogNDJSONParser.parseLine(line) {
                            continuation.yield(.entry(parsed))
                        }
                    }
                }
                if let trailing = buffer.flushStdoutTrailing(),
                   let parsed = UnifiedLogNDJSONParser.parseLine(trailing) {
                    continuation.yield(.entry(parsed))
                }

                let remainingErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                if let errText = String(data: remainingErr, encoding: .utf8), !errText.isEmpty {
                    buffer.appendStderr(errText)
                }

                if terminated.terminationStatus != 0 && terminated.terminationReason != .uncaughtSignal {
                    let errMsg = buffer.currentStderr()
                    let reason = errMsg.isEmpty ? "status \(terminated.terminationStatus)" : errMsg
                    continuation.yield(.status("Unified Log stream unavailable (\(reason))."))
                }
                continuation.finish()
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
                continuation.yield(.status("Unable to start Unified Log stream: \(error.localizedDescription)"))
                continuation.finish()
            }
        }
    }
}
