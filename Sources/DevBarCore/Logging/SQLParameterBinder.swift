import CoreFoundation
import Foundation

public struct BoundSQLResult: Equatable, Hashable, Sendable {
    public var rawSQL: String
    public var formattedSQL: String
    public var tokens: [StructuredToken]

    public init(rawSQL: String, formattedSQL: String, tokens: [StructuredToken]) {
        self.rawSQL = rawSQL
        self.formattedSQL = formattedSQL
        self.tokens = tokens
    }
}

public enum SQLParameterBinder {
    private static let parameterFieldNames: [String] = [
        "params", "parameters", "bindings", "args", "arguments", "values", "binds", "bindparams", "bind_params"
    ]

    public static func bind(
        sql: String,
        inJSONMessage message: String,
        keyPath: String
    ) -> BoundSQLResult? {
        guard let rootObject = extractJSONObject(from: message) else { return nil }
        let segments = parseKeyPath(keyPath)
        guard !segments.isEmpty else { return nil }

        let containers = resolveContainersAlongPath(root: rootObject, segments: segments)
        for dict in containers.reversed() {
            if let paramValue = findParameterValue(in: dict) {
                if let result = bind(sql: sql, parameterObject: paramValue) {
                    return result
                }
            }
        }
        return nil
    }

    public static func bindInline(sql: String, inMessage message: String) -> BoundSQLResult? {
        let lower = message.lowercased()
        for key in parameterFieldNames {
            var searchStart = lower.startIndex
            while let keyRange = lower.range(of: key, range: searchStart..<lower.endIndex) {
                let isBoundaryBefore = keyRange.lowerBound == lower.startIndex
                    || !isIdentifierChar(lower[lower.index(before: keyRange.lowerBound)])
                if isBoundaryBefore {
                    var cursor = keyRange.upperBound
                    while cursor < message.endIndex && message[cursor].isWhitespace {
                        cursor = message.index(after: cursor)
                    }
                    if cursor < message.endIndex && (message[cursor] == "=" || message[cursor] == ":") {
                        cursor = message.index(after: cursor)
                        while cursor < message.endIndex && message[cursor].isWhitespace {
                            cursor = message.index(after: cursor)
                        }
                        if cursor < message.endIndex,
                           let (rawCollection, collectionEnd) = extractBalancedCollection(in: message, from: cursor),
                           let parsed = parseParameterContainerString(rawCollection) {
                            let matchedSnippet = String(message[keyRange.lowerBound..<collectionEnd])
                            let cleanedSQL = stripInlineBindingSnippet(matchedSnippet, from: sql)
                            if let result = bind(sql: cleanedSQL, parameterObject: parsed) {
                                return result
                            }
                        }
                    }
                }
                searchStart = keyRange.upperBound
            }
        }
        return nil
    }

    public static func bind(sql: String, parameterObject: Any) -> BoundSQLResult? {
        if let str = parameterObject as? String,
           let parsed = parseParameterContainerString(str) {
            return bind(sql: sql, parameterObject: parsed)
        }
        if let array = parameterObject as? [Any] {
            return bind(sql: sql, positional: array)
        }
        if let dict = parameterObject as? [String: Any] {
            return bind(sql: sql, named: dict)
        }
        return nil
    }

    public static func bind(sql: String, positional: [Any]) -> BoundSQLResult? {
        let formattedValues = positional.map(formatSQLLiteral)
        guard !formattedValues.isEmpty else { return nil }
        return substitute(sql: sql, positional: formattedValues, named: nil)
    }

    public static func bind(sql: String, named: [String: Any]) -> BoundSQLResult? {
        guard !named.isEmpty else { return nil }
        var map: [String: String] = [:]
        map.reserveCapacity(named.count)
        for (rawKey, value) in named {
            let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = trimmed.hasPrefix(":") || trimmed.hasPrefix("@") || trimmed.hasPrefix("$")
                ? String(trimmed.dropFirst())
                : trimmed
            if !normalized.isEmpty {
                map[normalized] = formatSQLLiteral(value)
            }
        }
        guard !map.isEmpty else { return nil }
        return substitute(sql: sql, positional: nil, named: map)
    }

    // MARK: - Quote & Comment Aware Scanner

    private static func substitute(
        sql: String,
        positional: [String]?,
        named: [String: String]?
    ) -> BoundSQLResult? {
        var output = ""
        output.reserveCapacity(sql.count + 32)

        var idx = sql.startIndex
        var inSingleQuote = false
        var inDoubleQuote = false
        var inBacktick = false
        var inLineComment = false
        var inBlockComment = false

        var questionIndex = 0
        var maxDollarIndex = 0
        var substitutedCount = 0

        while idx < sql.endIndex {
            let ch = sql[idx]
            let nextIdx = sql.index(after: idx)
            let nextCh: Character? = nextIdx < sql.endIndex ? sql[nextIdx] : nil

            if inLineComment {
                output.append(ch)
                if ch == "\n" {
                    inLineComment = false
                }
                idx = nextIdx
                continue
            }

            if inBlockComment {
                output.append(ch)
                if ch == "*", nextCh == "/" {
                    output.append("/")
                    inBlockComment = false
                    idx = sql.index(after: nextIdx)
                } else {
                    idx = nextIdx
                }
                continue
            }

            if inSingleQuote {
                output.append(ch)
                if ch == "\\" && nextCh != nil {
                    output.append(nextCh!)
                    idx = sql.index(after: nextIdx)
                    continue
                }
                if ch == "'" {
                    if nextCh == "'" {
                        output.append("'")
                        idx = sql.index(after: nextIdx)
                        continue
                    }
                    inSingleQuote = false
                }
                idx = nextIdx
                continue
            }

            if inDoubleQuote {
                output.append(ch)
                if ch == "\"" {
                    if nextCh == "\"" {
                        output.append("\"")
                        idx = sql.index(after: nextIdx)
                        continue
                    }
                    inDoubleQuote = false
                }
                idx = nextIdx
                continue
            }

            if inBacktick {
                output.append(ch)
                if ch == "`" {
                    if nextCh == "`" {
                        output.append("`")
                        idx = sql.index(after: nextIdx)
                        continue
                    }
                    inBacktick = false
                }
                idx = nextIdx
                continue
            }

            // Comment starts
            if ch == "-", nextCh == "-" {
                inLineComment = true
                output.append("--")
                idx = sql.index(after: nextIdx)
                continue
            }
            if ch == "/", nextCh == "*" {
                inBlockComment = true
                output.append("/*")
                idx = sql.index(after: nextIdx)
                continue
            }

            // Quote starts
            if ch == "'" {
                inSingleQuote = true
                output.append(ch)
                idx = nextIdx
                continue
            }
            if ch == "\"" {
                inDoubleQuote = true
                output.append(ch)
                idx = nextIdx
                continue
            }
            if ch == "`" {
                inBacktick = true
                output.append(ch)
                idx = nextIdx
                continue
            }

            // Question-mark positional placeholder `?`
            if ch == "?" {
                guard let positional, questionIndex < positional.count else {
                    return nil
                }
                output.append(positional[questionIndex])
                questionIndex += 1
                substitutedCount += 1
                idx = nextIdx
                continue
            }

            // Dollar placeholders: `$1` positional or `$name` named
            if ch == "$" {
                let prevIsWord = idx > sql.startIndex && isIdentifierChar(sql[sql.index(before: idx)])
                if !prevIsWord, let nCh = nextCh {
                    if nCh.isNumber && nCh.isASCII {
                        var end = nextIdx
                        while end < sql.endIndex && sql[end].isNumber && sql[end].isASCII {
                            end = sql.index(after: end)
                        }
                        if end == sql.endIndex || !isIdentifierChar(sql[end]) {
                            guard let oneBased = Int(sql[nextIdx..<end]),
                                  oneBased >= 1,
                                  let positional,
                                  oneBased <= positional.count else {
                                return nil
                            }
                            maxDollarIndex = max(maxDollarIndex, oneBased)
                            output.append(positional[oneBased - 1])
                            substitutedCount += 1
                            idx = end
                            continue
                        }
                    } else if isIdentifierStart(nCh) {
                        var end = nextIdx
                        while end < sql.endIndex && isIdentifierChar(sql[end]) {
                            end = sql.index(after: end)
                        }
                        let name = String(sql[nextIdx..<end])
                        guard let replacement = lookupNamed(name, in: named) else {
                            return nil
                        }
                        output.append(replacement)
                        substitutedCount += 1
                        idx = end
                        continue
                    }
                }
            }

            // Colon or At named placeholder `:name` / `@name`
            if ch == ":" || ch == "@" {
                let prevChar: Character? = idx > sql.startIndex ? sql[sql.index(before: idx)] : nil
                let isPgTypeCast = ch == ":" && (prevChar == ":" || nextCh == ":")
                let prevIsWord = prevChar.map(isIdentifierChar) ?? false
                if !isPgTypeCast, !prevIsWord, let nCh = nextCh, isIdentifierStart(nCh) {
                    var end = nextIdx
                    while end < sql.endIndex && isIdentifierChar(sql[end]) {
                        end = sql.index(after: end)
                    }
                    let name = String(sql[nextIdx..<end])
                    guard let replacement = lookupNamed(name, in: named) else {
                        return nil
                    }
                    output.append(replacement)
                    substitutedCount += 1
                    idx = end
                    continue
                }
            }

            output.append(ch)
            idx = nextIdx
        }

        guard substitutedCount > 0 else { return nil }
        if let positional {
            if questionIndex > 0 && questionIndex != positional.count {
                return nil
            }
            if maxDollarIndex > 0 && maxDollarIndex != positional.count {
                return nil
            }
        }

        let formatted = output.contains("--")
            ? output
            : LogStructuredContentParser.formatSQL(output)
        let tokens = LogStructuredContentParser.tokenizeSQL(formatted)
        return BoundSQLResult(rawSQL: output, formattedSQL: formatted, tokens: tokens)
    }

    private static func lookupNamed(_ name: String, in map: [String: String]?) -> String? {
        guard let map else { return nil }
        if let exact = map[name] {
            return exact
        }
        return map.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    // MARK: - SQL Literal Escaping

    public static func formatSQLLiteral(_ value: Any) -> String {
        if value is NSNull {
            return "NULL"
        }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue ? "TRUE" : "FALSE"
            }
            return number.stringValue
        }
        if let boolVal = value as? Bool {
            return boolVal ? "TRUE" : "FALSE"
        }
        if let intVal = value as? Int {
            return String(intVal)
        }
        if let doubleVal = value as? Double {
            return String(doubleVal)
        }
        if let strVal = value as? String {
            return quoteSQLString(strVal)
        }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]),
           let jsonText = String(data: data, encoding: .utf8) {
            return quoteSQLString(jsonText)
        }
        return quoteSQLString(String(describing: value))
    }

    private static func quoteSQLString(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }

    // MARK: - JSON / Inline Parameter Extraction

    private static func extractJSONObject(from message: String) -> Any? {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: []),
           JSONSerialization.isValidJSONObject(obj) {
            return obj
        }
        guard let start = message.firstIndex(where: { $0 == "{" || $0 == "[" }) else {
            return nil
        }
        let slice = String(message[start...])
        if let data = slice.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: []),
           JSONSerialization.isValidJSONObject(obj) {
            return obj
        }
        // Scan balanced end when trailing text exists after JSON
        var depth = 0
        var inString = false
        var escaped = false
        var idx = start
        while idx < message.endIndex {
            let ch = message[idx]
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
                        let end = message.index(after: idx)
                        let candidate = String(message[start..<end])
                        if let data = candidate.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: data, options: []),
                           JSONSerialization.isValidJSONObject(obj) {
                            return obj
                        }
                        return nil
                    }
                }
            }
            idx = message.index(after: idx)
        }
        return nil
    }

    private enum KeySegment {
        case key(String)
        case index(Int)
    }

    private static func parseKeyPath(_ keyPath: String) -> [KeySegment] {
        var segments: [KeySegment] = []
        var current = ""
        var idx = keyPath.startIndex

        while idx < keyPath.endIndex {
            let ch = keyPath[idx]
            if ch == "." {
                if !current.isEmpty {
                    segments.append(.key(current))
                    current = ""
                }
                idx = keyPath.index(after: idx)
            } else if ch == "[" {
                if !current.isEmpty {
                    segments.append(.key(current))
                    current = ""
                }
                if let close = keyPath[idx...].firstIndex(of: "]") {
                    let numStr = String(keyPath[keyPath.index(after: idx)..<close])
                    if let n = Int(numStr) {
                        segments.append(.index(n))
                    }
                    idx = keyPath.index(after: close)
                } else {
                    break
                }
            } else {
                current.append(ch)
                idx = keyPath.index(after: idx)
            }
        }
        if !current.isEmpty {
            segments.append(.key(current))
        }
        return segments
    }

    private static func resolveContainersAlongPath(root: Any, segments: [KeySegment]) -> [[String: Any]] {
        var dicts: [[String: Any]] = []
        var current: Any = root

        for segment in segments {
            if let dict = current as? [String: Any] {
                dicts.append(dict)
                if case let .key(k) = segment, let next = dict[k] {
                    current = expandJSONIfString(next)
                } else {
                    break
                }
            } else if let array = current as? [Any], case let .index(i) = segment, array.indices.contains(i) {
                current = expandJSONIfString(array[i])
            } else {
                break
            }
        }
        // Only return the parent container and immediate grandparent container (if any)
        return Array(dicts.suffix(2))
    }

    private static func expandJSONIfString(_ value: Any) -> Any {
        guard let str = value as? String else { return value }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")),
              let data = trimmed.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data, options: []),
              JSONSerialization.isValidJSONObject(parsed) else {
            return value
        }
        return parsed
    }

    private static func findParameterValue(in dict: [String: Any]) -> Any? {
        for candidate in parameterFieldNames {
            if let exact = dict[candidate] {
                return exact
            }
            if let matched = dict.first(where: { $0.key.lowercased() == candidate })?.value {
                return matched
            }
        }
        return nil
    }

    private static func stripInlineBindingSnippet(_ snippet: String, from sql: String) -> String {
        guard let range = sql.range(of: snippet) else { return sql }
        var trimmed = sql
        trimmed.removeSubrange(range)
        return trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractBalancedCollection(in text: String, from start: String.Index) -> (String, String.Index)? {
        let opener = text[start]
        guard opener == "[" || opener == "{" else { return nil }
        var depth = 0
        var inSingle = false
        var inDouble = false
        var escaped = false
        var idx = start

        while idx < text.endIndex {
            let ch = text[idx]
            if escaped {
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "\"" && !inSingle {
                inDouble.toggle()
            } else if ch == "'" && !inDouble {
                inSingle.toggle()
            } else if !inSingle && !inDouble {
                if ch == "[" || ch == "{" {
                    depth += 1
                } else if ch == "]" || ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        let end = text.index(after: idx)
                        return (String(text[start..<end]), end)
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func parseParameterContainerString(_ raw: String) -> Any? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: []),
           JSONSerialization.isValidJSONObject(obj) {
            return obj
        }
        // Support single-quoted array literals such as `[42, 'paid', null]`
        if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
            return parseSingleQuotedArray(trimmed)
        }
        return nil
    }

    private static func parseSingleQuotedArray(_ raw: String) -> [Any]? {
        let inner = String(raw.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        if inner.isEmpty { return [] }
        var items: [Any] = []
        var idx = inner.startIndex

        while idx < inner.endIndex {
            while idx < inner.endIndex && (inner[idx].isWhitespace || inner[idx] == ",") {
                idx = inner.index(after: idx)
            }
            guard idx < inner.endIndex else { break }
            let ch = inner[idx]
            if ch == "'" || ch == "\"" {
                let quote = ch
                idx = inner.index(after: idx)
                var value = ""
                var escaped = false
                var closed = false
                while idx < inner.endIndex {
                    let c = inner[idx]
                    idx = inner.index(after: idx)
                    if escaped {
                        value.append(c)
                        escaped = false
                    } else if c == "\\" {
                        escaped = true
                    } else if c == quote {
                        if quote == "'" && idx < inner.endIndex && inner[idx] == "'" {
                            value.append("'")
                            idx = inner.index(after: idx)
                        } else {
                            closed = true
                            break
                        }
                    } else {
                        value.append(c)
                    }
                }
                guard closed else { return nil }
                items.append(value)
            } else {
                let start = idx
                while idx < inner.endIndex && inner[idx] != "," {
                    idx = inner.index(after: idx)
                }
                let token = String(inner[start..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
                let lower = token.lowercased()
                if lower == "null" || lower == "nil" {
                    items.append(NSNull())
                } else if lower == "true" {
                    items.append(true)
                } else if lower == "false" {
                    items.append(false)
                } else if let intVal = Int(token) {
                    items.append(intVal)
                } else if let dblVal = Double(token) {
                    items.append(dblVal)
                } else {
                    items.append(token)
                }
            }
        }
        return items
    }

    private static func isIdentifierStart(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch == "_")
    }

    private static func isIdentifierChar(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_")
    }
}
