import Foundation

/// Diagnostic snippets use UTF-16 coordinates to match TextKit.
public struct NoteSyntax: Sendable {
    public enum Style: Sendable { case key, literal, number, keyword, method, queryOperator, error, location, comment }
    public struct Token: Sendable {
        public let range: NSRange
        public let style: Style
    }
    public enum Kind: Sendable { case json, sql, query, stack }
    public struct Fold: Sendable, Equatable {
        public var range: NSRange
        public let kind: Kind
    }
    public private(set) var tokens: [Token] = []
    public private(set) var folds: [Fold] = []
    public static let limit = 65536
    private static let lexer = try! NSRegularExpression(pattern:
        #"//[^\r\n]*|--[^\r\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\\r\n])*+"|'(?:\\.|[^'\\\r\n])*+'|\x60[^\x60\r\n]*\x60|[.$]?[a-zA-Z_][\w$]*|-?\d+(?:\.\d+)?|[{}\[\]():;,]|\r?\n"#)
    private static let methods: Set<String> = [
        ".find", ".findone", ".findbyid", ".findmany", ".findunique", ".findby", ".findall",
        ".findfirst", ".aggregate", ".update", ".updatemany", ".insert", ".delete", ".create",
        ".populate", ".select", ".limit", ".sort", ".where", ".lean", ".exec", ".include",
        ".createquerybuilder", ".getmany", ".getone", ".orderby", ".andwhere"
    ]
    private static let starts: Set<String> = ["select", "insert", "update", "delete", "with", "alter", "create", "drop"]
    private static let keywords = starts.union([
        "from", "join", "on", "where", "as", "distinct", "in", "and", "or", "like", "not", "is",
        "order", "by", "group", "having", "asc", "desc", "left", "right", "inner", "outer", "values",
        "into", "table", "set", "limit", "offset", "returning", "union", "all", "case", "end", "when"
    ])
    private static let traces = try! NSRegularExpression(pattern:
        #"(?m)^[ \t]*([\w.]*(?:Error|Exception)|ERROR)\b[^\r\n]*((?:\r?\n[ \t]+at[ \t]+[^\r\n]+)*)"#)

    public init(_ source: String, offset: Int = 0) {
        let ns = source as NSString
        guard ns.length <= Self.limit, !Task.isCancelled else { return }
        let range = NSRange(location: 0, length: ns.length)
        func shifted(_ r: NSRange) -> NSRange { NSRange(location: offset + r.location, length: r.length) }
        var marked: [Token] = []
        var regions: [Fold] = []
        func mark(_ range: NSRange, _ style: Style) {
            marked.append(Token(range: shifted(range), style: style))
        }
        func fold(_ start: Int, _ end: Int, _ kind: Kind) {
            if end > start {
                regions.append(Fold(range: shifted(NSRange(location: start, length: end - start)), kind: kind))
            }
        }
        for trace in Self.traces.matches(in: source, range: range) {
            mark(trace.range(at: 1), .error)
            let frames = trace.range(at: 2)
            if frames.length > 0 {
                mark(frames, .location)
                fold(frames.location, NSMaxRange(frames), .stack)
            }
        }
        var stack: [(symbol: String, start: Int, kind: Kind)] = []
        var sql: Int?
        var previous = ""
        var previousRange = NSRange()
        var first = true
        var lineEnd = 0
        for (index, match) in Self.lexer.matches(in: source, range: range).enumerated() {
            if index % 128 == 0 && Task.isCancelled { return }
            let r = match.range
            let word = ns.substring(with: r).lowercased()
            if word.hasSuffix("\n") {
                if first, let start = sql { fold(start, lineEnd, .sql); sql = nil }
                first = true
                continue
            }
            let isStart = Self.starts.contains(word)
            if first, let start = sql, stack.isEmpty, !Self.keywords.contains(word) || isStart {
                fold(start, lineEnd, .sql)
                sql = nil
            }
            if first && isStart {
                if stack.last?.kind != .sql { stack.removeAll() }
                if sql == nil { sql = NSMaxRange(r) }
            }
            let inCode = sql != nil || !stack.isEmpty
            switch word {
            case "{", "[":
                stack.append((word, NSMaxRange(r), .json))
            case "(":
                if sql != nil || Self.methods.contains(previous) || !stack.isEmpty {
                    stack.append((word, NSMaxRange(r), sql == nil ? .query : .sql))
                }
            case "}", "]", ")":
                if let last = stack.last,
                   (last.symbol == "{" && word == "}") || (last.symbol == "[" && word == "]") || (last.symbol == "(" && word == ")") {
                    stack.removeLast()
                    fold(last.start, r.location, last.kind)
                } else { stack.removeAll() }
            case ";":
                if let start = sql { fold(start, r.location, .sql) }
                sql = nil
                stack.removeAll()
            case ":" where !stack.isEmpty:
                if !previous.hasPrefix("$") && previousRange.length > 0 { mark(previousRange, .key) }
            case _ where Self.methods.contains(word): mark(r, .method)
            case _ where word.hasPrefix("$") && inCode: mark(r, .queryOperator)
            case _ where sql != nil && Self.keywords.contains(word): mark(r, .keyword)
            case _ where word.hasPrefix("--") || word.hasPrefix("//") || word.hasPrefix("/*"): mark(r, .comment)
            case _ where inCode && (word.hasPrefix("\"") || word.hasPrefix("'") || ["true","false","null"].contains(word)): mark(r, .literal)
            case _ where inCode && (word.first?.isNumber == true || word.hasPrefix("-")): mark(r, .number)
            default: break
            }
            previous = word
            previousRange = r
            lineEnd = NSMaxRange(r)
            first = false
        }
        if let sql, stack.isEmpty { fold(sql, lineEnd, .sql) }
        tokens = marked
        folds = regions.sorted { $0.range.location < $1.range.location }
    }
}
