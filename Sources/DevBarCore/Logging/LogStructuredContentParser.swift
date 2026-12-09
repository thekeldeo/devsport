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

public struct ParsedStructuredLogContent: Equatable, Hashable, Sendable {
    public var kind: StructuredLogKind
    public var rawPayload: String
    public var formattedPayload: String
    public var tokens: [StructuredToken]

    public init(
        kind: StructuredLogKind,
        rawPayload: String,
        formattedPayload: String,
        tokens: [StructuredToken]
    ) {
        self.kind = kind
        self.rawPayload = rawPayload
        self.formattedPayload = formattedPayload
        self.tokens = tokens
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
        "BETWEEN", "EXISTS", "COUNT", "SUM", "AVG", "MIN", "MAX", "COALESCE", "CAST"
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

    // MARK: - JSON Detection & Formatting

    private static func detectJSONWithRange(
        in message: String
    ) -> (startIndex: String.Index, content: ParsedStructuredLogContent)? {
        // Cheap O(n) pre-check
        guard message.contains("{") || message.contains("[") else { return nil }

        var idx = message.startIndex
        while idx < message.endIndex {
            let ch = message[idx]
            if ch == "{" || ch == "[" {
                if let endIdx = scanBalancedJSONEnd(in: message, from: idx) {
                    let raw = String(message[idx..<endIdx])
                    if let formatted = prettyPrintJSON(raw) {
                        let tokens = tokenizeJSON(formatted)
                        return (
                            idx,
                            ParsedStructuredLogContent(
                                kind: .json,
                                rawPayload: raw,
                                formattedPayload: formatted,
                                tokens: tokens
                            )
                        )
                    }
                }
            }
            idx = message.index(after: idx)
        }
        return nil
    }

    private static func scanBalancedJSONEnd(in text: String, from start: String.Index) -> String.Index? {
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
                        return text.index(after: idx)
                    }
                    if depth < 0 {
                        return nil
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func prettyPrintJSON(_ raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: []) else {
            return nil
        }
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
                    if isValidSQLStructure(rawCandidate, leadingKeyword: word) {
                        let formatted = formatSQL(rawCandidate)
                        let tokens = tokenizeSQL(formatted)
                        return (
                            idx,
                            ParsedStructuredLogContent(
                                kind: .sql,
                                rawPayload: rawCandidate,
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
                  fromIndex >= 2,
                  fromIndex + 1 < words.count else {
                return false
            }
            let tableWord = words[fromIndex + 1]
            if englishArticlesAfterFrom.contains(tableWord.lower) {
                return false
            }
            // Guard against prose like "select an option from users"
            let projectionWords = words[1..<fromIndex]
            let projectionText = sqlProjectionSlice(sql)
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

            if ch == "'" || ch == "\"" {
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
                        if idx < formatted.endIndex && formatted[idx] == quote {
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
