import Foundation

public struct DecodedJWTInsight: Identifiable, Equatable, Hashable, Sendable {
    public enum ExpiryStatus: Equatable, Hashable, Sendable {
        case valid(expiresAt: Date)
        case expired(expiredAt: Date)
        case notYetValid(notBefore: Date)
        case noExpiry

        public var label: String {
            switch self {
            case .valid: return "Valid"
            case .expired: return "Expired"
            case .notYetValid: return "Not Yet Valid"
            case .noExpiry: return "No Expiry"
            }
        }

        public var isExpired: Bool {
            if case .expired = self { return true }
            return false
        }
    }

    public var id: String { rawToken }
    public var rawToken: String
    public var headerJSON: String
    public var payloadJSON: String
    public var issuedAt: Date?
    public var expiresAt: Date?
    public var notBefore: Date?
    public var issuedAtFormatted: String?
    public var expiresAtFormatted: String?
    public var notBeforeFormatted: String?
    public var expiryStatus: ExpiryStatus

    public init(
        rawToken: String,
        headerJSON: String,
        payloadJSON: String,
        issuedAt: Date? = nil,
        expiresAt: Date? = nil,
        notBefore: Date? = nil,
        issuedAtFormatted: String? = nil,
        expiresAtFormatted: String? = nil,
        notBeforeFormatted: String? = nil,
        expiryStatus: ExpiryStatus
    ) {
        self.rawToken = rawToken
        self.headerJSON = headerJSON
        self.payloadJSON = payloadJSON
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.notBefore = notBefore
        self.issuedAtFormatted = issuedAtFormatted
        self.expiresAtFormatted = expiresAtFormatted
        self.notBeforeFormatted = notBeforeFormatted
        self.expiryStatus = expiryStatus
    }
}

public struct DecodedEpochInsight: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(fieldName ?? "")::\(rawValue)" }
    public var fieldName: String?
    public var rawValue: String
    public var date: Date
    public var utcISO8601: String
    public var localFormatted: String
    public var isMilliseconds: Bool

    public init(
        fieldName: String? = nil,
        rawValue: String,
        date: Date,
        utcISO8601: String,
        localFormatted: String,
        isMilliseconds: Bool
    ) {
        self.fieldName = fieldName
        self.rawValue = rawValue
        self.date = date
        self.utcISO8601 = utcISO8601
        self.localFormatted = localFormatted
        self.isMilliseconds = isMilliseconds
    }
}

public struct URLQueryParameterItem: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(index)::\(name)" }
    public var index: Int
    public var name: String
    public var value: String

    public init(index: Int, name: String, value: String) {
        self.index = index
        self.name = name
        self.value = value
    }
}

public struct DecodedURLInsight: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { rawURL }
    public var rawURL: String
    public var baseURL: String
    public var queryParameters: [URLQueryParameterItem]

    public init(rawURL: String, baseURL: String, queryParameters: [URLQueryParameterItem]) {
        self.rawURL = rawURL
        self.baseURL = baseURL
        self.queryParameters = queryParameters
    }
}

public struct SourceFileLocationInsight: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(resolvedPath):\(line):\(column ?? 0)" }
    public var rawReference: String
    public var resolvedPath: String
    public var displayPath: String
    public var line: Int
    public var column: Int?

    public init(
        rawReference: String,
        resolvedPath: String,
        displayPath: String,
        line: Int,
        column: Int? = nil
    ) {
        self.rawReference = rawReference
        self.resolvedPath = resolvedPath
        self.displayPath = displayPath
        self.line = line
        self.column = column
    }
}

public struct LogNoteDeveloperInsights: Equatable, Hashable, Sendable {
    public var jwts: [DecodedJWTInsight]
    public var epochs: [DecodedEpochInsight]
    public var urls: [DecodedURLInsight]
    public var sourceLocations: [SourceFileLocationInsight]

    public static let empty = LogNoteDeveloperInsights()

    public var isEmpty: Bool {
        jwts.isEmpty && epochs.isEmpty && urls.isEmpty && sourceLocations.isEmpty
    }

    public init(
        jwts: [DecodedJWTInsight] = [],
        epochs: [DecodedEpochInsight] = [],
        urls: [DecodedURLInsight] = [],
        sourceLocations: [SourceFileLocationInsight] = []
    ) {
        self.jwts = jwts
        self.epochs = epochs
        self.urls = urls
        self.sourceLocations = sourceLocations
    }
}

public enum LogNoteValueDecoder {
    private static let maxScanCharacters = 256 * 1024
    private static let maxItemsPerCategory = 8
    private static let minEpochSeconds: Double = 1_000_000_000 // ~2001-09-09
    private static let maxEpochSeconds: Double = 4_102_444_800 // 2100-01-01
    private static let timestampKeyTokens: [String] = [
        "time", "ts", "timestamp", "at", "date", "exp", "iat", "nbf",
        "created", "updated", "since", "until", "deadline", "expires", "issued"
    ]

    public static func analyze(
        message: String,
        workingDirectory: String? = nil,
        referenceDate: Date = Date(),
        timeZone: TimeZone = .current,
        fileExists: (String) -> Bool = defaultFileExists
    ) -> LogNoteDeveloperInsights {
        guard !message.isEmpty else { return .empty }
        let bounded = message.count > maxScanCharacters
            ? String(message.prefix(maxScanCharacters))
            : message

        let jwts = decodeJWTs(in: bounded, referenceDate: referenceDate, timeZone: timeZone)
        let epochs = decodeEpochs(in: bounded, timeZone: timeZone)
        let urls = decodeURLs(in: bounded)
        let sourceLocations = decodeSourceLocations(
            in: bounded,
            workingDirectory: workingDirectory,
            fileExists: fileExists
        )

        return LogNoteDeveloperInsights(
            jwts: jwts,
            epochs: epochs,
            urls: urls,
            sourceLocations: sourceLocations
        )
    }

    public static func defaultFileExists(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
    }

    // MARK: - JWT Decoder

    public static func decodeJWTs(
        in text: String,
        referenceDate: Date = Date(),
        timeZone: TimeZone = .current
    ) -> [DecodedJWTInsight] {
        let pattern = #"(?<![A-Za-z0-9_-])(eyJ[A-Za-z0-9_-]{2,}\.[A-Za-z0-9_-]{2,}\.[A-Za-z0-9_-]*)(?![A-Za-z0-9_-])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))

        var seen = Set<String>()
        var results: [DecodedJWTInsight] = []

        for match in matches {
            if results.count >= maxItemsPerCategory { break }
            let token = nsText.substring(with: match.range(at: 1))
            guard seen.insert(token).inserted else { continue }
            if let decoded = decodeSingleJWT(token, referenceDate: referenceDate, timeZone: timeZone) {
                results.append(decoded)
            }
        }
        return results
    }

    private static func decodeSingleJWT(
        _ token: String,
        referenceDate: Date,
        timeZone: TimeZone
    ) -> DecodedJWTInsight? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        guard let headerData = decodeBase64URL(String(parts[0])),
              let payloadData = decodeBase64URL(String(parts[1])),
              let headerObj = try? JSONSerialization.jsonObject(with: headerData, options: []) as? [String: Any],
              let payloadObj = try? JSONSerialization.jsonObject(with: payloadData, options: []) as? [String: Any],
              let headerJSON = prettyJSON(headerObj),
              let payloadJSON = prettyJSON(payloadObj) else {
            return nil
        }

        let iatDate = extractNumericDate(from: payloadObj["iat"])
        let expDate = extractNumericDate(from: payloadObj["exp"])
        let nbfDate = extractNumericDate(from: payloadObj["nbf"])

        let status: DecodedJWTInsight.ExpiryStatus
        if let nbfDate, referenceDate < nbfDate {
            status = .notYetValid(notBefore: nbfDate)
        } else if let expDate {
            status = referenceDate >= expDate ? .expired(expiredAt: expDate) : .valid(expiresAt: expDate)
        } else {
            status = .noExpiry
        }

        return DecodedJWTInsight(
            rawToken: token,
            headerJSON: headerJSON,
            payloadJSON: payloadJSON,
            issuedAt: iatDate,
            expiresAt: expDate,
            notBefore: nbfDate,
            issuedAtFormatted: iatDate.map { formatLocalAndUTC($0, timeZone: timeZone) },
            expiresAtFormatted: expDate.map { formatLocalAndUTC($0, timeZone: timeZone) },
            notBeforeFormatted: nbfDate.map { formatLocalAndUTC($0, timeZone: timeZone) },
            expiryStatus: status
        )
    }

    private static func decodeBase64URL(_ input: String) -> Data? {
        var base64 = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: base64)
    }

    private static func extractNumericDate(from raw: Any?) -> Date? {
        guard let raw else { return nil }
        if let number = raw as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            let val = number.doubleValue
            guard val > 0 else { return nil }
            return Date(timeIntervalSince1970: val > 10_000_000_000 ? val / 1000.0 : val)
        }
        return nil
    }

    // MARK: - Unix Epoch Decoder

    public static func decodeEpochs(in text: String, timeZone: TimeZone = .current) -> [DecodedEpochInsight] {
        var results: [DecodedEpochInsight] = []
        var seen = Set<String>()

        func appendEpoch(fieldName: String?, rawValue: String, numericValue: Double) {
            guard results.count < maxItemsPerCategory else { return }
            let isMillis: Bool
            let seconds: Double
            if numericValue >= minEpochSeconds * 1000.0 && numericValue <= maxEpochSeconds * 1000.0 {
                isMillis = true
                seconds = numericValue / 1000.0
            } else if numericValue >= minEpochSeconds && numericValue <= maxEpochSeconds {
                isMillis = false
                seconds = numericValue
            } else {
                return
            }
            let dedupKey = "\(fieldName ?? "")::\(rawValue)"
            guard seen.insert(dedupKey).inserted else { return }
            let date = Date(timeIntervalSince1970: seconds)
            results.append(
                DecodedEpochInsight(
                    fieldName: fieldName,
                    rawValue: rawValue,
                    date: date,
                    utcISO8601: formatUTCISO8601(date, includeMillis: isMillis),
                    localFormatted: formatLocalTimestamp(date, timeZone: timeZone, includeMillis: isMillis),
                    isMilliseconds: isMillis
                )
            )
        }

        // 1. JSON fields with timestamp-like keys
        if let jsonObj = extractFirstJSONObject(in: text) {
            collectEpochsFromJSON(jsonObj, depth: 0) { key, raw, val in
                appendEpoch(fieldName: key, rawValue: raw, numericValue: val)
            }
        }

        // 2. Explicit key=epoch or key:epoch patterns in log text
        let pattern = #"(?<![A-Za-z0-9_])([A-Za-z_][A-Za-z0-9_.-]{0,40})\s*[=:]\s*(\d{10}|\d{13})(?!\d)"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let nsText = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
            for match in matches {
                if results.count >= maxItemsPerCategory { break }
                let key = nsText.substring(with: match.range(at: 1))
                guard isTimestampKey(key) else { continue }
                let digits = nsText.substring(with: match.range(at: 2))
                if let val = Double(digits) {
                    appendEpoch(fieldName: key, rawValue: digits, numericValue: val)
                }
            }
        }

        return results
    }

    private static func collectEpochsFromJSON(
        _ value: Any,
        depth: Int,
        emit: (String, String, Double) -> Void
    ) {
        guard depth <= 6 else { return }
        if let dict = value as? [String: Any] {
            for key in dict.keys.sorted() {
                guard let child = dict[key] else { continue }
                if isTimestampKey(key) {
                    if let num = child as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
                        let d = num.doubleValue
                        if isPlausible10Or13DigitEpoch(d) {
                            let raw = String(Int64(d.rounded()))
                            emit(key, raw, d)
                        }
                    } else if let str = child as? String {
                        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                        if (trimmed.count == 10 || trimmed.count == 13),
                           trimmed.allSatisfy(\.isNumber),
                           let d = Double(trimmed) {
                            emit(key, trimmed, d)
                        }
                    }
                }
                collectEpochsFromJSON(child, depth: depth + 1, emit: emit)
            }
        } else if let array = value as? [Any] {
            for item in array {
                collectEpochsFromJSON(item, depth: depth + 1, emit: emit)
            }
        }
    }

    private static func isPlausible10Or13DigitEpoch(_ value: Double) -> Bool {
        (value >= minEpochSeconds && value <= maxEpochSeconds)
            || (value >= minEpochSeconds * 1000.0 && value <= maxEpochSeconds * 1000.0)
    }

    private static func isTimestampKey(_ key: String) -> Bool {
        let lower = key.lowercased()
        let parts = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        for token in timestampKeyTokens {
            if lower == token || parts.contains(token) {
                return true
            }
            if token.count >= 4 && lower.contains(token) {
                return true
            }
        }
        // camelCase suffixes like createdAt / updatedAt / expiresAt
        if key.hasSuffix("At") || key.hasSuffix("Timestamp") || key.hasSuffix("Time") || key.hasSuffix("Ms") {
            return true
        }
        return false
    }

    // MARK: - URL Query Decoder

    public static func decodeURLs(in text: String) -> [DecodedURLInsight] {
        let pattern = #"https?://[^\s"'<>\]\)}]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))

        var seen = Set<String>()
        var results: [DecodedURLInsight] = []

        for match in matches {
            if results.count >= maxItemsPerCategory { break }
            var raw = nsText.substring(with: match.range)
            while let last = raw.last, ",.;:!?)}\"'".contains(last) {
                raw.removeLast()
            }
            guard raw.contains("?"),
                  seen.insert(raw).inserted,
                  var components = URLComponents(string: raw),
                  let items = components.queryItems,
                  !items.isEmpty else {
                continue
            }
            components.queryItems = nil
            components.fragment = nil
            let base = components.string ?? raw
            let queryParams = items.enumerated().map { idx, item in
                URLQueryParameterItem(index: idx, name: item.name, value: item.value ?? "")
            }
            results.append(DecodedURLInsight(rawURL: raw, baseURL: base, queryParameters: queryParams))
        }
        return results
    }

    // MARK: - Stack-Trace Source File Locations

    public static func decodeSourceLocations(
        in text: String,
        workingDirectory: String?,
        fileExists: (String) -> Bool = defaultFileExists
    ) -> [SourceFileLocationInsight] {
        var results: [SourceFileLocationInsight] = []
        var seen = Set<String>()

        func tryAdd(rawRef: String, path: String, line: Int, column: Int?) {
            guard results.count < maxItemsPerCategory, line > 0 else { return }
            let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedPath.isEmpty,
                  !trimmedPath.hasPrefix("http:"),
                  !trimmedPath.hasPrefix("https:") else { return }

            let candidatePath: String
            if trimmedPath.hasPrefix("/") {
                candidatePath = trimmedPath
            } else if trimmedPath.hasPrefix("~/") {
                candidatePath = (NSHomeDirectory() as NSString).appendingPathComponent(String(trimmedPath.dropFirst(2)))
            } else if let cwd = workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines), !cwd.isEmpty {
                candidatePath = (cwd as NSString).appendingPathComponent(trimmedPath)
            } else {
                return
            }

            let resolved = CanonicalPath.resolve(candidatePath)
            guard fileExists(resolved) else { return }
            let key = "\(resolved):\(line):\(column ?? 0)"
            guard seen.insert(key).inserted else { return }
            results.append(
                SourceFileLocationInsight(
                    rawReference: rawRef,
                    resolvedPath: resolved,
                    displayPath: trimmedPath,
                    line: line,
                    column: column
                )
            )
        }

        let nsText = text as NSString

        // 1. Python style: File "/path/to/file.py", line 42
        let pythonPattern = #"File\s+"([^"\n]+)",\s+line\s+(\d+)"#
        if let pyRegex = try? NSRegularExpression(pattern: pythonPattern) {
            for match in pyRegex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
                if results.count >= maxItemsPerCategory { break }
                let rawRef = nsText.substring(with: match.range)
                let path = nsText.substring(with: match.range(at: 1))
                if let line = Int(nsText.substring(with: match.range(at: 2))) {
                    tryAdd(rawRef: rawRef, path: path, line: line, column: nil)
                }
            }
        }

        // 2. Standard path:line or path:line:col
        let stdPattern = #"(?<![A-Za-z0-9_:/])((?:~?/|(?:\.{1,2}/)?[A-Za-z0-9_.-]+/)[A-Za-z0-9_./+\- @]+?\.[A-Za-z0-9]{1,12}):(\d+)(?::(\d+))?"#
        if let stdRegex = try? NSRegularExpression(pattern: stdPattern) {
            for match in stdRegex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
                if results.count >= maxItemsPerCategory { break }
                let rawRef = nsText.substring(with: match.range)
                let path = nsText.substring(with: match.range(at: 1))
                let line = Int(nsText.substring(with: match.range(at: 2))) ?? 0
                let colRange = match.range(at: 3)
                let col = colRange.location != NSNotFound ? Int(nsText.substring(with: colRange)) : nil
                tryAdd(rawRef: rawRef, path: path, line: line, column: col)
            }
        }

        return results
    }

    // MARK: - Formatting Helpers

    private static func prettyJSON(_ object: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(
                  withJSONObject: object,
                  options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
              ) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func formatUTCISO8601(_ date: Date, includeMillis: Bool) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = includeMillis
            ? [.withInternetDateTime, .withFractionalSeconds]
            : [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private static func formatLocalTimestamp(_ date: Date, timeZone: TimeZone, includeMillis: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = includeMillis ? "yyyy-MM-dd HH:mm:ss.SSS zzz" : "yyyy-MM-dd HH:mm:ss zzz"
        return formatter.string(from: date)
    }

    private static func formatLocalAndUTC(_ date: Date, timeZone: TimeZone) -> String {
        let local = formatLocalTimestamp(date, timeZone: timeZone, includeMillis: false)
        let utc = formatUTCISO8601(date, includeMillis: false)
        return "\(local) (\(utc))"
    }

    private static func extractFirstJSONObject(in text: String) -> Any? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: []),
           JSONSerialization.isValidJSONObject(obj) {
            return obj
        }
        guard let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }) else {
            return nil
        }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" || ch == "[" {
                    depth += 1
                } else if ch == "}" || ch == "]" {
                    depth -= 1
                    if depth == 0 {
                        let end = text.index(after: idx)
                        let candidate = String(text[start..<end])
                        if let data = candidate.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: data, options: []),
                           JSONSerialization.isValidJSONObject(obj) {
                            return obj
                        }
                        return nil
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }
}
