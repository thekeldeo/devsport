import Foundation

public enum StructuredLogKind: String, Equatable, Hashable, Sendable {
    case json
    case sql

    public var pillLabel: String {
        switch self {
        case .json: return "{JSON}"
        case .sql: return "SQL"
        }
    }
}

public enum StructuredTokenKind: Equatable, Hashable, Sendable {
    case key
    case string
    case number
    case booleanNull
    case keyword
    case punctuation
    case plain
}

public struct StructuredToken: Equatable, Hashable, Sendable {
    public var text: String
    public var kind: StructuredTokenKind

    public init(text: String, kind: StructuredTokenKind) {
        self.text = text
        self.kind = kind
    }
}

public struct EmbeddedStructuredField: Equatable, Hashable, Identifiable, Sendable {
    public var keyPath: String
    public var kind: StructuredLogKind
    public var rawPayload: String
    public var formattedPayload: String
    public var tokens: [StructuredToken]

    public var id: String { "\(keyPath)::\(kind.rawValue)" }

    public init(
        keyPath: String,
        kind: StructuredLogKind,
        rawPayload: String,
        formattedPayload: String,
        tokens: [StructuredToken]
    ) {
        self.keyPath = keyPath
        self.kind = kind
        self.rawPayload = rawPayload
        self.formattedPayload = formattedPayload
        self.tokens = tokens
    }
}

public struct StructuredLogBadgeInfo: Equatable, Hashable, Sendable {
    public var primaryKind: StructuredLogKind
    public var hasEmbeddedSQL: Bool
    public var hasEmbeddedJSON: Bool

    public init(
        primaryKind: StructuredLogKind,
        hasEmbeddedSQL: Bool = false,
        hasEmbeddedJSON: Bool = false
    ) {
        self.primaryKind = primaryKind
        self.hasEmbeddedSQL = hasEmbeddedSQL
        self.hasEmbeddedJSON = hasEmbeddedJSON
    }
}

public struct ParsedStructuredLogContent: Equatable, Hashable, Sendable {
    public var kind: StructuredLogKind
    public var rawPayload: String
    public var formattedPayload: String
    public var tokens: [StructuredToken]
    public var embeddedFields: [EmbeddedStructuredField]

    public var hasEmbeddedSQL: Bool {
        embeddedFields.contains { $0.kind == .sql }
    }

    public var hasEmbeddedJSON: Bool {
        embeddedFields.contains { $0.kind == .json }
    }

    public var embeddedSQLFields: [EmbeddedStructuredField] {
        embeddedFields.filter { $0.kind == .sql }
    }

    public var embeddedJSONFields: [EmbeddedStructuredField] {
        embeddedFields.filter { $0.kind == .json }
    }

    public init(
        kind: StructuredLogKind,
        rawPayload: String,
        formattedPayload: String,
        tokens: [StructuredToken],
        embeddedFields: [EmbeddedStructuredField] = []
    ) {
        self.kind = kind
        self.rawPayload = rawPayload
        self.formattedPayload = formattedPayload
        self.tokens = tokens
        self.embeddedFields = embeddedFields
    }
}

public enum LogStructuredContentParser {
    private static let sqlStartKeywords = [
        "SELECT", "INSERT", "UPDATE", "DELETE", "WITH", "CREATE", "ALTER", "DROP"
    ]

    private static let sqlKeywordSet: Set<String> = [
        "SELECT", "DISTINCT", "FROM", "WHERE", "AND", "OR", "NOT", "IN", "IS", "NULL",
        "TRUE", "FALSE", "AS", "ON", "JOIN", "INNER", "LEFT", "RIGHT", "FULL", "OUTER",
        "CROSS", "GROUP", "BY", "ORDER", "ASC", "DESC", "HAVING", "LIMIT", "OFFSET",
        "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE", "RETURNING", "WITH",
        "RECURSIVE", "UNION", "ALL", "EXCEPT", "INTERSECT", "CREATE", "ALTER", "DROP",
        "TABLE", "INDEX", "UNIQUE", "VIEW", "MATERIALIZED", "SEQUENCE", "SCHEMA",
        "DATABASE", "TRIGGER", "FUNCTION", "PROCEDURE", "TYPE", "POLICY", "EXTENSION",
        "IF", "EXISTS", "CASCADE", "RESTRICT", "PRIMARY", "KEY", "FOREIGN", "REFERENCES",
        "DEFAULT", "CONSTRAINT", "CASE", "WHEN", "THEN", "ELSE", "END", "LIKE", "ILIKE",
        "BETWEEN", "EXISTS", "COUNT", "SUM", "AVG", "MIN", "MAX", "COALESCE", "CAST", "ISNULL"
    ]

    private static let sqlClauseStarters: [String] = [
        "LEFT OUTER JOIN",
        "RIGHT OUTER JOIN",
        "FULL OUTER JOIN",
        "INNER JOIN",
        "LEFT JOIN",
        "RIGHT JOIN",
        "FULL JOIN",
        "CROSS JOIN",
        "UNION ALL",
        "GROUP BY",
        "ORDER BY",
        "DELETE FROM",
        "INSERT INTO",
        "FROM",
        "WHERE",
        "JOIN",
        "ON",
        "AND",
        "OR",
        "HAVING",
        "LIMIT",
        "OFFSET",
        "VALUES",
        "SET",
        "RETURNING",
        "UNION"
    ]

    private static let englishArticlesAfterFrom: Set<String> = [
        "the", "a", "an", "this", "that", "these", "those", "my", "your", "our", "his", "her", "their"
    ]

    private static let ddlTargets: Set<String> = [
        "TABLE", "INDEX", "UNIQUE", "VIEW", "MATERIALIZED", "SEQUENCE",
        "SCHEMA", "DATABASE", "TRIGGER", "FUNCTION", "PROCEDURE", "TYPE", "POLICY", "EXTENSION"
    ]

    public static func parse(_ message: String) -> ParsedStructuredLogContent? {
        guard !message.isEmpty else { return nil }

        let jsonMatch = detectJSONWithRange(in: message)
        let sqlMatch = detectSQLWithRange(in: message)

        switch (jsonMatch, sqlMatch) {
        case let (.some(json), .some(sql)):
            if sql.startIndex < json.startIndex {
                return sql.content
            }
            return json.content
        case let (.some(json), .none):
            return json.content
        case let (.none, .some(sql)):
            return sql.content
        case (.none, .none):
            return nil
        }
    }

    public static func detectJSON(in message: String) -> ParsedStructuredLogContent? {
        detectJSONWithRange(in: message)?.content
    }

    public static func detectSQL(in message: String) -> ParsedStructuredLogContent? {
        detectSQLWithRange(in: message)?.content
    }

    private static let maxJSONCandidateAttempts = 24
    private static let maxJSONCandidateBytes = 256 * 1024

    public static func mightContainStructuredContent(_ message: String) -> Bool {
        guard !message.isEmpty else { return false }
        let utf8 = message.utf8
        var firstOpenBrace: String.UTF8View.Index?
        var lastCloseBrace: String.UTF8View.Index?
        var hasCloseBracket = false
        var hasPlausibleArrayOpen = false

        var idx = utf8.startIndex
        while idx < utf8.endIndex {
            let byte = utf8[idx]
            switch byte {
            case 0x7B: // {
                if firstOpenBrace == nil { firstOpenBrace = idx }
            case 0x7D: // }
                lastCloseBrace = idx
            case 0x5D: // ]
                hasCloseBracket = true
            case 0x5B: // [
                if !hasPlausibleArrayOpen && isPlausibleJSONArrayStart(utf8: utf8, at: idx) {
                    hasPlausibleArrayOpen = true
                }
            default:
                break
            }
            idx = utf8.index(after: idx)
        }

        if let open = firstOpenBrace, let close = lastCloseBrace, open < close {
            return true
        }
        if hasPlausibleArrayOpen && hasCloseBracket {
            return true
        }
        return containsSQLStartKeyword(message)
    }

    public static func detectBadgeInfo(in message: String) -> StructuredLogBadgeInfo? {
        guard !message.isEmpty, mightContainStructuredContent(message) else { return nil }

        let jsonRange = findFirstValidJSON(in: message)
        let sqlStart: String.Index?
        if let jsonRange {
            if jsonRange.startIndex == message.startIndex {
                sqlStart = nil
            } else {
                sqlStart = findFirstValidSQLStart(in: String(message[..<jsonRange.startIndex]))
            }
        } else {
            sqlStart = findFirstValidSQLStart(in: message)
        }

        if sqlStart != nil {
            return StructuredLogBadgeInfo(primaryKind: .sql)
        }
        if let jsonRange {
            var hasSQL = false
            var hasJSON = false
            scanEmbeddedFlags(in: jsonRange.object, depth: 0, hasSQL: &hasSQL, hasJSON: &hasJSON)
            return StructuredLogBadgeInfo(
                primaryKind: .json,
                hasEmbeddedSQL: hasSQL,
                hasEmbeddedJSON: hasJSON
            )
        }
        return nil
    }

    public static func formatJSONWithExpandedNestedStrings(
        _ rawJSON: String,
        maxDepth: Int = 4
    ) -> (formatted: String, tokens: [StructuredToken])? {
        guard let data = rawJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: []),
              JSONSerialization.isValidJSONObject(object) else {
            return nil
        }
        let expanded = expandNestedJSONStrings(in: object, depth: 0, maxDepth: maxDepth)
        guard let formatted = prettyPrintJSONObject(expanded) else {
            return nil
        }
        return (formatted: formatted, tokens: tokenizeJSON(formatted))
    }

    // MARK: - JSON Detection & Formatting

    private static func findFirstValidJSON(
        in message: String
    ) -> (startIndex: String.Index, raw: String, object: Any)? {
        guard (message.contains("{") && message.contains("}")) || (message.contains("[") && message.contains("]")) else { return nil }

        let utf8 = message.utf8
        var failedAttempts = 0
        var idx = utf8.startIndex
        while idx < utf8.endIndex {
            if Task.isCancelled { return nil }
            let byte = utf8[idx]
            if byte == 0x7B || byte == 0x5B { // '{' or '['
                let plausible = byte == 0x7B
                    ? isPlausibleJSONObjectStart(utf8: utf8, at: idx)
                    : isPlausibleJSONArrayStart(utf8: utf8, at: idx)
                if plausible {
                    if let endIdx = scanBalancedJSONEnd(in: message, from: idx, maxBytes: maxJSONCandidateBytes) {
                        let raw = String(message[idx..<endIdx])
                        if let data = raw.data(using: .utf8),
                           let object = try? JSONSerialization.jsonObject(with: data, options: []),
                           JSONSerialization.isValidJSONObject(object) {
                            return (idx, raw, object)
                        }
                    }
                    failedAttempts += 1
                    if failedAttempts >= maxJSONCandidateAttempts {
                        return nil
                    }
                }
            }
            idx = utf8.index(after: idx)
        }
        return nil
    }

    private static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    private static func isPlausibleJSONObjectStart(utf8: String.UTF8View, at braceIdx: String.UTF8View.Index) -> Bool {
        var i = utf8.index(after: braceIdx)
        while i < utf8.endIndex && isASCIIWhitespace(utf8[i]) {
            i = utf8.index(after: i)
        }
        guard i < utf8.endIndex else { return false }
        let b = utf8[i]
        return b == 0x22 || b == 0x7D // '"' or '}'
    }

    private static func isPlausibleJSONArrayStart(utf8: String.UTF8View, at bracketIdx: String.UTF8View.Index) -> Bool {
        var i = utf8.index(after: bracketIdx)
        while i < utf8.endIndex && isASCIIWhitespace(utf8[i]) {
            i = utf8.index(after: i)
        }
        guard i < utf8.endIndex else { return false }
        let b = utf8[i]
        switch b {
        case 0x7B, 0x5B, 0x22, 0x5D: // '{', '[', '"', ']'
            return true
        case 0x74: // 't' -> true
            return matchesLiteralToken(utf8: utf8, from: i, bytes: [0x74, 0x72, 0x75, 0x65])
        case 0x66: // 'f' -> false
            return matchesLiteralToken(utf8: utf8, from: i, bytes: [0x66, 0x61, 0x6C, 0x73, 0x65])
        case 0x6E: // 'n' -> null
            return matchesLiteralToken(utf8: utf8, from: i, bytes: [0x6E, 0x75, 0x6C, 0x6C])
        case 0x2D, 0x30...0x39: // '-' or '0'...'9'
            if b == 0x2D {
                i = utf8.index(after: i)
                guard i < utf8.endIndex, (0x30...0x39).contains(utf8[i]) else { return false }
            }
            while i < utf8.endIndex && (0x30...0x39).contains(utf8[i]) {
                i = utf8.index(after: i)
            }
            if i < utf8.endIndex && utf8[i] == 0x2E { // '.'
                i = utf8.index(after: i)
                guard i < utf8.endIndex, (0x30...0x39).contains(utf8[i]) else { return false }
                while i < utf8.endIndex && (0x30...0x39).contains(utf8[i]) {
                    i = utf8.index(after: i)
                }
            }
            if i < utf8.endIndex && (utf8[i] == 0x65 || utf8[i] == 0x45) { // 'e' / 'E'
                i = utf8.index(after: i)
                if i < utf8.endIndex && (utf8[i] == 0x2B || utf8[i] == 0x2D) { // '+' / '-'
                    i = utf8.index(after: i)
                }
                guard i < utf8.endIndex, (0x30...0x39).contains(utf8[i]) else { return false }
                while i < utf8.endIndex && (0x30...0x39).contains(utf8[i]) {
                    i = utf8.index(after: i)
                }
            }
            while i < utf8.endIndex && isASCIIWhitespace(utf8[i]) {
                i = utf8.index(after: i)
            }
            guard i < utf8.endIndex else { return false }
            return utf8[i] == 0x2C || utf8[i] == 0x5D // ',' or ']'
        default:
            return false
        }
    }

    private static func matchesLiteralToken(utf8: String.UTF8View, from start: String.UTF8View.Index, bytes: [UInt8]) -> Bool {
        var i = start
        for expected in bytes {
            guard i < utf8.endIndex, utf8[i] == expected else { return false }
            i = utf8.index(after: i)
        }
        guard i < utf8.endIndex else { return false }
        let next = utf8[i]
        return isASCIIWhitespace(next) || next == 0x2C || next == 0x5D // ws, ',', or ']'
    }

    private static func detectJSONWithRange(
        in message: String
    ) -> (startIndex: String.Index, content: ParsedStructuredLogContent)? {
        guard let found = findFirstValidJSON(in: message),
              let formatted = prettyPrintJSONObject(found.object) else {
            return nil
        }
        let tokens = tokenizeJSON(formatted)
        var embedded: [EmbeddedStructuredField] = []
        collectEmbeddedFields(from: found.object, keyPath: "", depth: 0, into: &embedded)
        return (
            found.startIndex,
            ParsedStructuredLogContent(
                kind: .json,
                rawPayload: found.raw,
                formattedPayload: formatted,
                tokens: tokens,
                embeddedFields: embedded
            )
        )
    }

    private static func scanEmbeddedFlags(
        in value: Any,
        depth: Int,
        hasSQL: inout Bool,
        hasJSON: inout Bool
    ) {
        guard depth <= 6, !(hasSQL && hasJSON) else { return }
        if let dict = value as? [String: Any] {
            for (_, v) in dict {
                scanEmbeddedFlags(in: v, depth: depth + 1, hasSQL: &hasSQL, hasJSON: &hasJSON)
                if hasSQL && hasJSON { return }
            }
        } else if let array = value as? [Any] {
            for v in array {
                scanEmbeddedFlags(in: v, depth: depth + 1, hasSQL: &hasSQL, hasJSON: &hasJSON)
                if hasSQL && hasJSON { return }
            }
        } else if let str = value as? String {
            guard str.count <= 100_000 else { return }
            if !hasJSON, isNestedJSONString(str) {
                hasJSON = true
            } else if !hasSQL, findFirstValidSQLStart(in: str) != nil {
                hasSQL = true
            }
        }
    }

    private static func collectEmbeddedFields(
        from value: Any,
        keyPath: String,
        depth: Int,
        into results: inout [EmbeddedStructuredField]
    ) {
        guard depth <= 6 else { return }
        if let dict = value as? [String: Any] {
            for key in dict.keys.sorted() {
                guard let child = dict[key] else { continue }
                let childPath = keyPath.isEmpty ? key : "\(keyPath).\(key)"
                collectEmbeddedFields(from: child, keyPath: childPath, depth: depth + 1, into: &results)
            }
        } else if let array = value as? [Any] {
            for (idx, child) in array.enumerated() {
                let childPath = "\(keyPath)[\(idx)]"
                collectEmbeddedFields(from: child, keyPath: childPath, depth: depth + 1, into: &results)
            }
        } else if let str = value as? String {
            guard str.count <= 100_000 else { return }
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let label = keyPath.isEmpty ? "value" : keyPath
            if ((trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))),
               let formatted = prettyPrintJSON(trimmed) {
                results.append(
                    EmbeddedStructuredField(
                        keyPath: label,
                        kind: .json,
                        rawPayload: trimmed,
                        formattedPayload: formatted,
                        tokens: tokenizeJSON(formatted)
                    )
                )
            } else if let sql = detectSQL(in: str) {
                results.append(
                    EmbeddedStructuredField(
                        keyPath: label,
                        kind: .sql,
                        rawPayload: sql.rawPayload,
                        formattedPayload: sql.formattedPayload,
                        tokens: sql.tokens
                    )
                )
            }
        }
    }

    private static func isNestedJSONString(_ str: String) -> Bool {
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")),
              let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: []) else {
            return false
        }
        return JSONSerialization.isValidJSONObject(obj)
    }

    private static func expandNestedJSONStrings(
        in value: Any,
        depth: Int,
        maxDepth: Int
    ) -> Any {
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            out.reserveCapacity(dict.count)
            for (k, v) in dict {
                out[k] = expandNestedJSONStrings(in: v, depth: depth, maxDepth: maxDepth)
            }
            return out
        }
        if let array = value as? [Any] {
            return array.map { expandNestedJSONStrings(in: $0, depth: depth, maxDepth: maxDepth) }
        }
        if depth < maxDepth, let str = value as? String, str.count <= 100_000 {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if ((trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))),
               let data = trimmed.data(using: .utf8),
               let nestedObj = try? JSONSerialization.jsonObject(with: data, options: []),
               JSONSerialization.isValidJSONObject(nestedObj) {
                return expandNestedJSONStrings(in: nestedObj, depth: depth + 1, maxDepth: maxDepth)
            }
        }
        return value
    }

    private static func scanBalancedJSONEnd(in text: String, from start: String.Index, maxBytes: Int = Int.max) -> String.Index? {
        let utf8 = text.utf8
        var depth = 0
        var inString = false
        var escaped = false
        var idx = start
        var scannedBytes = 0

        while idx < utf8.endIndex {
            scannedBytes += 1
            if scannedBytes > maxBytes {
                return nil
            }
            let byte = utf8[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if byte == 0x5C { // '\\'
                    escaped = true
                } else if byte == 0x22 { // '"'
                    inString = false
                }
            } else {
                if byte == 0x22 { // '"'
                    inString = true
                } else if byte == 0x7B || byte == 0x5B { // '{' or '['
                    depth += 1
                } else if byte == 0x7D || byte == 0x5D { // '}' or ']'
                    depth -= 1
                    if depth == 0 {
                        return utf8.index(after: idx)
                    }
                    if depth < 0 {
                        return nil
                    }
                }
            }
            idx = utf8.index(after: idx)
        }
        return nil
    }

    private static func prettyPrintJSON(_ raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: []) else {
            return nil
        }
        return prettyPrintJSONObject(object)
    }

    private static func prettyPrintJSONObject(_ object: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let formattedData = try? JSONSerialization.data(
                  withJSONObject: object,
                  options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
              ),
              let formatted = String(data: formattedData, encoding: .utf8) else {
            return nil
        }
        return formatted
    }

    public static func tokenizeJSON(_ formatted: String) -> [StructuredToken] {
        var tokens: [StructuredToken] = []
        var idx = formatted.startIndex

        while idx < formatted.endIndex {
            let ch = formatted[idx]

            if ch.isWhitespace {
                let start = idx
                while idx < formatted.endIndex && formatted[idx].isWhitespace {
                    idx = formatted.index(after: idx)
                }
                tokens.append(StructuredToken(text: String(formatted[start..<idx]), kind: .plain))
                continue
            }

            if ch == "\"" {
                let start = idx
                idx = formatted.index(after: idx)
                var escaped = false
                while idx < formatted.endIndex {
                    let c = formatted[idx]
                    idx = formatted.index(after: idx)
                    if escaped {
                        escaped = false
                    } else if c == "\\" {
                        escaped = true
                    } else if c == "\"" {
                        break
                    }
                }
                let literal = String(formatted[start..<idx])
                var lookahead = idx
                while lookahead < formatted.endIndex && formatted[lookahead].isWhitespace {
                    lookahead = formatted.index(after: lookahead)
                }
                let isKey = lookahead < formatted.endIndex && formatted[lookahead] == ":"
                tokens.append(StructuredToken(text: literal, kind: isKey ? .key : .string))
                continue
            }

            if ch == "{" || ch == "}" || ch == "[" || ch == "]" || ch == ":" || ch == "," {
                tokens.append(StructuredToken(text: String(ch), kind: .punctuation))
                idx = formatted.index(after: idx)
                continue
            }

            if ch == "-" || ch.isNumber {
                let start = idx
                idx = formatted.index(after: idx)
                while idx < formatted.endIndex {
                    let c = formatted[idx]
                    if c.isNumber || c == "." || c == "e" || c == "E" || c == "+" || c == "-" {
                        idx = formatted.index(after: idx)
                    } else {
                        break
                    }
                }
                tokens.append(StructuredToken(text: String(formatted[start..<idx]), kind: .number))
                continue
            }

            if ch.isLetter {
                let start = idx
                while idx < formatted.endIndex && formatted[idx].isLetter {
                    idx = formatted.index(after: idx)
                }
                let word = String(formatted[start..<idx])
                let kind: StructuredTokenKind = (word == "true" || word == "false" || word == "null")
                    ? .booleanNull
                    : .plain
                tokens.append(StructuredToken(text: word, kind: kind))
                continue
            }

            tokens.append(StructuredToken(text: String(ch), kind: .plain))
            idx = formatted.index(after: idx)
        }

        return tokens
    }

    // MARK: - SQL Detection & Formatting

    private static func containsSQLStartKeyword(_ message: String) -> Bool {
        let result = message.utf8.withContiguousStorageIfAvailable { bytes -> Bool in
            containsSQLStartKeyword(in: bytes)
        }
        if let result { return result }
        let copy = Array(message.utf8)
        return copy.withUnsafeBufferPointer { containsSQLStartKeyword(in: $0) }
    }

    private static func containsSQLStartKeyword(in bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        let count = bytes.count
        var i = 0
        while i < count {
            let b = bytes[i]
            let lower = b | 0x20
            if lower == 0x73 || lower == 0x69 || lower == 0x75 || lower == 0x64 || lower == 0x77 || lower == 0x63 || lower == 0x61 {
                let prevIsWord = i > 0 && isASCIIWordByte(bytes[i - 1])
                if !prevIsWord {
                    let rem = count - i
                    if rem >= 4 {
                        if matchKeyword(bytes, at: i, word: (0x77, 0x69, 0x74, 0x68)) // with
                            || matchKeyword(bytes, at: i, word: (0x64, 0x72, 0x6F, 0x70)) { // drop
                            return true
                        }
                    }
                    if rem >= 5 && matchKeyword5(bytes, at: i, word: (0x61, 0x6C, 0x74, 0x65, 0x72)) { // alter
                        return true
                    }
                    if rem >= 6 {
                        if matchKeyword6(bytes, at: i, word: (0x73, 0x65, 0x6C, 0x65, 0x63, 0x74)) // select
                            || matchKeyword6(bytes, at: i, word: (0x69, 0x6E, 0x73, 0x65, 0x72, 0x74)) // insert
                            || matchKeyword6(bytes, at: i, word: (0x75, 0x70, 0x64, 0x61, 0x74, 0x65)) // update
                            || matchKeyword6(bytes, at: i, word: (0x64, 0x65, 0x6C, 0x65, 0x74, 0x65)) // delete
                            || matchKeyword6(bytes, at: i, word: (0x63, 0x72, 0x65, 0x61, 0x74, 0x65)) { // create
                            return true
                        }
                    }
                }
            }
            i += 1
        }
        return false
    }

    private static func isASCIIWordByte(_ b: UInt8) -> Bool {
        (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || (b >= 0x30 && b <= 0x39) || b == 0x5F
    }

    private static func matchKeyword(_ bytes: UnsafeBufferPointer<UInt8>, at i: Int, word: (UInt8, UInt8, UInt8, UInt8)) -> Bool {
        guard (bytes[i] | 0x20) == word.0,
              (bytes[i + 1] | 0x20) == word.1,
              (bytes[i + 2] | 0x20) == word.2,
              (bytes[i + 3] | 0x20) == word.3 else { return false }
        return i + 4 == bytes.count || !isASCIIWordByte(bytes[i + 4])
    }

    private static func matchKeyword5(_ bytes: UnsafeBufferPointer<UInt8>, at i: Int, word: (UInt8, UInt8, UInt8, UInt8, UInt8)) -> Bool {
        guard (bytes[i] | 0x20) == word.0,
              (bytes[i + 1] | 0x20) == word.1,
              (bytes[i + 2] | 0x20) == word.2,
              (bytes[i + 3] | 0x20) == word.3,
              (bytes[i + 4] | 0x20) == word.4 else { return false }
        return i + 5 == bytes.count || !isASCIIWordByte(bytes[i + 5])
    }

    private static func matchKeyword6(_ bytes: UnsafeBufferPointer<UInt8>, at i: Int, word: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)) -> Bool {
        guard (bytes[i] | 0x20) == word.0,
              (bytes[i + 1] | 0x20) == word.1,
              (bytes[i + 2] | 0x20) == word.2,
              (bytes[i + 3] | 0x20) == word.3,
              (bytes[i + 4] | 0x20) == word.4,
              (bytes[i + 5] | 0x20) == word.5 else { return false }
        return i + 6 == bytes.count || !isASCIIWordByte(bytes[i + 6])
    }

    private static func findFirstValidSQLStart(in message: String) -> String.Index? {
        guard containsSQLStartKeyword(message) else {
            return nil
        }

        var idx = message.startIndex
        while idx < message.endIndex {
            if Task.isCancelled { return nil }
            let ch = message[idx]
            if isWordStart(ch) && isWordBoundaryBefore(message, at: idx) {
                let wordEnd = scanWordEnd(in: message, from: idx)
                let word = String(message[idx..<wordEnd]).uppercased()
                if sqlStartKeywords.contains(word) {
                    let enclosingQuote: Character? = idx > message.startIndex
                        ? {
                            let prev = message[message.index(before: idx)]
                            return (prev == "\"" || prev == "'") ? prev : nil
                        }()
                        : nil

                    let rawCandidate = extractSQLSpan(in: message, from: idx, enclosingQuote: enclosingQuote)
                    let normalizedCandidate = (enclosingQuote != nil && (rawCandidate.contains("\\n") || rawCandidate.contains("\\t")))
                        ? rawCandidate
                            .replacingOccurrences(of: "\\r\\n", with: "\n")
                            .replacingOccurrences(of: "\\n", with: "\n")
                            .replacingOccurrences(of: "\\t", with: "\t")
                        : rawCandidate
                    if isValidSQLStructure(normalizedCandidate, leadingKeyword: word) {
                        return idx
                    }
                }
                idx = wordEnd
                continue
            }
            idx = message.index(after: idx)
        }
        return nil
    }

    private static func detectSQLWithRange(
        in message: String
    ) -> (startIndex: String.Index, content: ParsedStructuredLogContent)? {
        // Cheap O(n) pre-check
        let upper = message.uppercased()
        guard sqlStartKeywords.contains(where: { upper.contains($0) }) else {
            return nil
        }

        var idx = message.startIndex
        while idx < message.endIndex {
            if Task.isCancelled { return nil }
            let ch = message[idx]
            if isWordStart(ch) && isWordBoundaryBefore(message, at: idx) {
                let wordEnd = scanWordEnd(in: message, from: idx)
                let word = String(message[idx..<wordEnd]).uppercased()
                if sqlStartKeywords.contains(word) {
                    let enclosingQuote: Character? = idx > message.startIndex
                        ? {
                            let prev = message[message.index(before: idx)]
                            return (prev == "\"" || prev == "'") ? prev : nil
                        }()
                        : nil

                    let rawCandidate = extractSQLSpan(in: message, from: idx, enclosingQuote: enclosingQuote)
                    let normalizedCandidate = (enclosingQuote != nil && (rawCandidate.contains("\\n") || rawCandidate.contains("\\t")))
                        ? rawCandidate
                            .replacingOccurrences(of: "\\r\\n", with: "\n")
                            .replacingOccurrences(of: "\\n", with: "\n")
                            .replacingOccurrences(of: "\\t", with: "\t")
                        : rawCandidate
                    if isValidSQLStructure(normalizedCandidate, leadingKeyword: word) {
                        let formatted = formatSQL(normalizedCandidate)
                        let tokens = tokenizeSQL(formatted)
                        return (
                            idx,
                            ParsedStructuredLogContent(
                                kind: .sql,
                                rawPayload: normalizedCandidate,
                                formattedPayload: formatted,
                                tokens: tokens
                            )
                        )
                    }
                }
                idx = wordEnd
                continue
            }
            idx = message.index(after: idx)
        }
        return nil
    }

    private static func extractSQLSpan(
        in message: String,
        from start: String.Index,
        enclosingQuote: Character?
    ) -> String {
        var idx = start
        var inSingleQuote = false
        var inDoubleQuote = false
        var escaped = false

        while idx < message.endIndex {
            let ch = message[idx]
            if escaped {
                escaped = false
                idx = message.index(after: idx)
                continue
            }
            if ch == "\\" {
                escaped = true
                idx = message.index(after: idx)
                continue
            }

            if let quote = enclosingQuote, !inSingleQuote, !inDoubleQuote, ch == quote {
                break
            }

            if ch == "'" && !inDoubleQuote {
                inSingleQuote.toggle()
            } else if ch == "\"" && !inSingleQuote {
                inDoubleQuote.toggle()
            } else if !inSingleQuote && !inDoubleQuote && ch == ";" {
                idx = message.index(after: idx)
                break
            }
            idx = message.index(after: idx)
        }

        return String(message[start..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isValidSQLStructure(_ sql: String, leadingKeyword: String) -> Bool {
        let words = extractUnquotedSQLWords(sql)
        guard words.count >= 3 else { return false }

        switch leadingKeyword {
        case "SELECT":
            guard let fromIndex = words.firstIndex(where: { $0.upper == "FROM" }),
                  fromIndex + 1 < words.count else {
                return false
            }
            let projectionText = sqlProjectionSlice(sql)
            guard !projectionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  fromIndex >= 2 || projectionText.contains("*") else {
                return false
            }
            let tableWord = words[fromIndex + 1]
            if englishArticlesAfterFrom.contains(tableWord.lower) {
                return false
            }
            // Guard against prose like "select an option from users"
            let projectionWords = words[1..<fromIndex]
            let hasStructuredProjection = projectionText.contains("*")
                || projectionText.contains(",")
                || projectionText.contains("(")
                || projectionText.contains(".")
                || projectionWords.contains(where: { $0.upper == "AS" || $0.upper == "DISTINCT" })
            if !hasStructuredProjection && projectionWords.count > 1 {
                return false
            }
            return isValidIdentifierWord(tableWord.raw)

        case "INSERT":
            guard words.count >= 4,
                  words[1].upper == "INTO",
                  isValidIdentifierWord(words[2].raw) else {
                return false
            }
            let hasBody = words.dropFirst(3).contains { $0.upper == "VALUES" || $0.upper == "SELECT" }
            return hasBody || sql.contains("(")

        case "UPDATE":
            guard words.count >= 4,
                  isValidIdentifierWord(words[1].raw),
                  !englishArticlesAfterFrom.contains(words[1].lower),
                  let setIndex = words.dropFirst(2).firstIndex(where: { $0.upper == "SET" }),
                  setIndex + 1 < words.count else {
                return false
            }
            return sql.contains("=")

        case "DELETE":
            guard words.count >= 3,
                  words[1].upper == "FROM",
                  !englishArticlesAfterFrom.contains(words[2].lower),
                  isValidIdentifierWord(words[2].raw) else {
                return false
            }
            if words.count > 3 {
                let nextUpper = words[3].upper
                return nextUpper == "WHERE"
                    || nextUpper == "RETURNING"
                    || nextUpper == "USING"
                    || nextUpper == "ORDER"
                    || nextUpper == "LIMIT"
                    || nextUpper == "AS"
            }
            return true

        case "WITH":
            let startIdx = (words.count > 1 && words[1].upper == "RECURSIVE") ? 2 : 1
            guard words.count >= startIdx + 3,
                  isValidIdentifierWord(words[startIdx].raw),
                  words[startIdx + 1].upper == "AS" else {
                return false
            }
            return sql.contains("(")

        case "CREATE", "ALTER", "DROP":
            return ddlTargets.contains(words[1].upper)

        default:
            return false
        }
    }

    private struct SQLWord {
        let raw: String
        let upper: String
        let lower: String
    }

    private static func extractUnquotedSQLWords(_ sql: String) -> [SQLWord] {
        var result: [SQLWord] = []
        var idx = sql.startIndex
        var inSingle = false
        var inDouble = false
        var escaped = false

        while idx < sql.endIndex {
            let ch = sql[idx]
            if escaped {
                escaped = false
                idx = sql.index(after: idx)
                continue
            }
            if ch == "\\" {
                escaped = true
                idx = sql.index(after: idx)
                continue
            }
            if ch == "'" && !inDouble {
                inSingle.toggle()
                idx = sql.index(after: idx)
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
                idx = sql.index(after: idx)
                continue
            }
            if !inSingle && !inDouble && isWordStart(ch) {
                let start = idx
                while idx < sql.endIndex && (sql[idx].isLetter || sql[idx].isNumber || sql[idx] == "_" || sql[idx] == ".") {
                    idx = sql.index(after: idx)
                }
                let raw = String(sql[start..<idx])
                result.append(SQLWord(raw: raw, upper: raw.uppercased(), lower: raw.lowercased()))
                continue
            }
            idx = sql.index(after: idx)
        }

        return result
    }

    private static func sqlProjectionSlice(_ sql: String) -> String {
        let upper = sql.uppercased()
        guard let selectRange = upper.range(of: "SELECT"),
              let fromRange = upper.range(of: "FROM", range: selectRange.upperBound..<upper.endIndex) else {
            return ""
        }
        return String(sql[selectRange.upperBound..<fromRange.lowerBound])
    }

    private static func isValidIdentifierWord(_ raw: String) -> Bool {
        let stripped = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"`[]"))
        guard let first = stripped.first else { return false }
        return first.isLetter || first == "_"
    }

    public static func formatSQL(_ raw: String) -> String {
        // Collapse internal newlines/runs of whitespace outside quotes, then insert clause breaks
        var normalized = ""
        var idx = raw.startIndex
        var inSingle = false
        var inDouble = false
        var lastWasSpace = false

        while idx < raw.endIndex {
            let ch = raw[idx]
            if ch == "'" && !inDouble {
                inSingle.toggle()
                normalized.append(ch)
                lastWasSpace = false
            } else if ch == "\"" && !inSingle {
                inDouble.toggle()
                normalized.append(ch)
                lastWasSpace = false
            } else if !inSingle && !inDouble && ch.isWhitespace {
                if !lastWasSpace && !normalized.isEmpty {
                    normalized.append(" ")
                    lastWasSpace = true
                }
            } else {
                normalized.append(ch)
                lastWasSpace = false
            }
            idx = raw.index(after: idx)
        }
        normalized = normalized.trimmingCharacters(in: .whitespacesAndNewlines)

        var output = ""
        var cursor = normalized.startIndex
        var parenDepth = 0
        inSingle = false
        inDouble = false

        while cursor < normalized.endIndex {
            let ch = normalized[cursor]
            if ch == "'" && !inDouble {
                inSingle.toggle()
                output.append(ch)
                cursor = normalized.index(after: cursor)
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
                output.append(ch)
                cursor = normalized.index(after: cursor)
                continue
            }
            if !inSingle && !inDouble {
                if ch == "(" {
                    parenDepth += 1
                    output.append(ch)
                    cursor = normalized.index(after: cursor)
                    continue
                }
                if ch == ")" {
                    parenDepth = max(0, parenDepth - 1)
                    output.append(ch)
                    cursor = normalized.index(after: cursor)
                    continue
                }

                if parenDepth == 0 && !output.isEmpty && isWordBoundaryBefore(normalized, at: cursor) {
                    if let matchedClause = matchClauseStarter(in: normalized, at: cursor) {
                        // Trim trailing space before inserting newline
                        while output.last == " " {
                            output.removeLast()
                        }
                        let isSubClause = matchedClause == "AND" || matchedClause == "OR" || matchedClause == "ON"
                        output.append("\n")
                        if isSubClause {
                            output.append("  ")
                        }
                        let end = normalized.index(cursor, offsetBy: matchedClause.count)
                        output.append(contentsOf: normalized[cursor..<end])
                        cursor = end
                        continue
                    }
                }
            }

            output.append(ch)
            cursor = normalized.index(after: cursor)
        }

        return output
    }

    private static func matchClauseStarter(in text: String, at index: String.Index) -> String? {
        let remaining = text[index...]
        for clause in sqlClauseStarters {
            guard remaining.count >= clause.count else { continue }
            let candidateEnd = text.index(index, offsetBy: clause.count)
            let candidate = String(text[index..<candidateEnd])
            if candidate.uppercased() == clause {
                if candidateEnd == text.endIndex || !isWordChar(text[candidateEnd]) {
                    return clause
                }
            }
        }
        return nil
    }

    public static func tokenizeSQL(_ formatted: String) -> [StructuredToken] {
        var tokens: [StructuredToken] = []
        var idx = formatted.startIndex

        while idx < formatted.endIndex {
            let ch = formatted[idx]

            if ch.isWhitespace {
                let start = idx
                while idx < formatted.endIndex && formatted[idx].isWhitespace {
                    idx = formatted.index(after: idx)
                }
                tokens.append(StructuredToken(text: String(formatted[start..<idx]), kind: .plain))
                continue
            }

            if ch == "'" || ch == "\"" || ch == "`" {
                let quote = ch
                let start = idx
                idx = formatted.index(after: idx)
                var escaped = false
                while idx < formatted.endIndex {
                    let c = formatted[idx]
                    idx = formatted.index(after: idx)
                    if escaped {
                        escaped = false
                    } else if c == "\\" {
                        escaped = true
                    } else if c == quote {
                        // Handle doubled SQL quote ''
                        if quote != "`" && idx < formatted.endIndex && formatted[idx] == quote {
                            idx = formatted.index(after: idx)
                        } else {
                            break
                        }
                    }
                }
                let literal = String(formatted[start..<idx])
                tokens.append(StructuredToken(text: literal, kind: quote == "'" ? .string : .key))
                continue
            }

            if ch.isNumber {
                let start = idx
                while idx < formatted.endIndex && (formatted[idx].isNumber || formatted[idx] == ".") {
                    idx = formatted.index(after: idx)
                }
                tokens.append(StructuredToken(text: String(formatted[start..<idx]), kind: .number))
                continue
            }

            if isWordStart(ch) {
                let start = idx
                while idx < formatted.endIndex && isWordChar(formatted[idx]) {
                    idx = formatted.index(after: idx)
                }
                let word = String(formatted[start..<idx])
                let upper = word.uppercased()
                if upper == "NULL" || upper == "TRUE" || upper == "FALSE" {
                    tokens.append(StructuredToken(text: word, kind: .booleanNull))
                } else if sqlKeywordSet.contains(upper) {
                    tokens.append(StructuredToken(text: word, kind: .keyword))
                } else {
                    tokens.append(StructuredToken(text: word, kind: .plain))
                }
                continue
            }

            if "(),;*=<>!+-/.".contains(ch) {
                tokens.append(StructuredToken(text: String(ch), kind: .punctuation))
                idx = formatted.index(after: idx)
                continue
            }

            tokens.append(StructuredToken(text: String(ch), kind: .plain))
            idx = formatted.index(after: idx)
        }

        return tokens
    }

    // MARK: - Character Helpers

    private static func isWordStart(_ ch: Character) -> Bool {
        ch.isLetter || ch == "_"
    }

    private static func isWordChar(_ ch: Character) -> Bool {
        ch.isLetter || ch.isNumber || ch == "_"
    }

    private static func isWordBoundaryBefore(_ text: String, at index: String.Index) -> Bool {
        guard index > text.startIndex else { return true }
        let prev = text[text.index(before: index)]
        return !isWordChar(prev)
    }

    private static func scanWordEnd(in text: String, from start: String.Index) -> String.Index {
        var idx = start
        while idx < text.endIndex && isWordChar(text[idx]) {
            idx = text.index(after: idx)
        }
        return idx
    }
}
