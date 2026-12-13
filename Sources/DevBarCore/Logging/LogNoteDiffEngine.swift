import CoreFoundation
import Foundation

public enum JSONDiffValue: Equatable, Hashable, Sendable {
    case object([String: JSONDiffValue])
    case array([JSONDiffValue])
    case string(String)
    case int(Int64)
    case double(Double)
    case bool(Bool)
    case null

    public var displayString: String {
        switch self {
        case let .object(dict):
            return Self.prettyJSONString(from: toJSONObject()) ?? "{\(dict.count) keys}"
        case let .array(arr):
            return Self.prettyJSONString(from: toJSONObject()) ?? "[\(arr.count) items]"
        case let .string(str):
            return "\"\(str)\""
        case let .int(val):
            return String(val)
        case let .double(val):
            return String(val)
        case let .bool(val):
            return val ? "true" : "false"
        case .null:
            return "null"
        }
    }

    public static func parse(from rawJSON: String, expandNestedJSON: Bool, maxDepth: Int = 12) -> JSONDiffValue? {
        guard let data = rawJSON.data(using: .utf8),
              let rawObject = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        return fromFoundation(rawObject, expandNestedJSON: expandNestedJSON, depth: 0, maxDepth: maxDepth)
    }

    private static func fromFoundation(
        _ value: Any,
        expandNestedJSON: Bool,
        depth: Int,
        maxDepth: Int
    ) -> JSONDiffValue {
        if expandNestedJSON, depth < maxDepth, let str = value as? String, str.count <= 100_000 {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if ((trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))),
               let data = trimmed.data(using: .utf8),
               let nested = try? JSONSerialization.jsonObject(with: data, options: []),
               JSONSerialization.isValidJSONObject(nested) {
                return fromFoundation(nested, expandNestedJSON: expandNestedJSON, depth: depth + 1, maxDepth: maxDepth)
            }
        }

        if let dict = value as? [String: Any] {
            var mapped: [String: JSONDiffValue] = [:]
            mapped.reserveCapacity(dict.count)
            for (k, v) in dict {
                mapped[k] = fromFoundation(v, expandNestedJSON: expandNestedJSON, depth: depth + 1, maxDepth: maxDepth)
            }
            return .object(mapped)
        }

        if let array = value as? [Any] {
            return .array(array.map {
                fromFoundation($0, expandNestedJSON: expandNestedJSON, depth: depth + 1, maxDepth: maxDepth)
            })
        }

        if value is NSNull {
            return .null
        }

        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            let objCType = String(cString: number.objCType)
            if objCType == "d" || objCType == "f" {
                let d = number.doubleValue
                if d.rounded() == d, d >= Double(Int64.min), d <= Double(Int64.max), !number.stringValue.contains(".") {
                    return .int(number.int64Value)
                }
                return .double(d)
            }
            return .int(number.int64Value)
        }

        if let boolVal = value as? Bool {
            return .bool(boolVal)
        }

        if let str = value as? String {
            return .string(str)
        }

        return .string(String(describing: value))
    }

    private func toJSONObject() -> Any {
        switch self {
        case let .object(dict):
            return dict.mapValues { $0.toJSONObject() }
        case let .array(arr):
            return arr.map { $0.toJSONObject() }
        case let .string(str):
            return str
        case let .int(val):
            return NSNumber(value: val)
        case let .double(val):
            return NSNumber(value: val)
        case let .bool(val):
            return NSNumber(value: val)
        case .null:
            return NSNull()
        }
    }

    private static func prettyJSONString(from obj: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(
                  withJSONObject: obj,
                  options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
              ) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}

public enum DiffChangeKind: String, Equatable, Hashable, Sendable {
    case unchanged
    case added
    case removed
    case modified

    public var badgeLabel: String {
        switch self {
        case .unchanged: return "Same"
        case .added: return "Added"
        case .removed: return "Removed"
        case .modified: return "Changed"
        }
    }
}

public struct JSONDiffEntry: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(path)::\(change.rawValue)" }
    public var path: String
    public var change: DiffChangeKind
    public var leftValue: String?
    public var rightValue: String?

    public init(path: String, change: DiffChangeKind, leftValue: String? = nil, rightValue: String? = nil) {
        self.path = path
        self.change = change
        self.leftValue = leftValue
        self.rightValue = rightValue
    }
}

public enum LineDiffKind: String, Equatable, Hashable, Sendable {
    case unchanged
    case removed
    case added
}

public struct LineDiffRow: Identifiable, Equatable, Hashable, Sendable {
    public var id: Int
    public var kind: LineDiffKind
    public var leftLineNumber: Int?
    public var rightLineNumber: Int?
    public var text: String

    public init(
        id: Int,
        kind: LineDiffKind,
        leftLineNumber: Int? = nil,
        rightLineNumber: Int? = nil,
        text: String
    ) {
        self.id = id
        self.kind = kind
        self.leftLineNumber = leftLineNumber
        self.rightLineNumber = rightLineNumber
        self.text = text
    }
}

public enum LogNoteDiffPayload: Equatable, Sendable {
    case semanticJSON(entries: [JSONDiffEntry], isTruncated: Bool)
    case lineDiff(rows: [LineDiffRow])
}

public struct LogNoteDiffResult: Equatable, Sendable {
    public var leftNoteID: UUID
    public var rightNoteID: UUID
    public var payload: LogNoteDiffPayload

    public var changeCount: Int {
        switch payload {
        case let .semanticJSON(entries, _):
            return entries.filter { $0.change != .unchanged }.count
        case let .lineDiff(rows):
            return rows.filter { $0.kind != .unchanged }.count
        }
    }

    public var isIdentical: Bool {
        changeCount == 0
    }

    public init(leftNoteID: UUID, rightNoteID: UUID, payload: LogNoteDiffPayload) {
        self.leftNoteID = leftNoteID
        self.rightNoteID = rightNoteID
        self.payload = payload
    }

    public func formattedSummary(
        leftLabel: String = "Left",
        rightLabel: String = "Right",
        changesOnly: Bool = true
    ) -> String {
        var lines: [String] = [
            "--- \(leftLabel)",
            "+++ \(rightLabel)"
        ]
        switch payload {
        case let .semanticJSON(entries, isTruncated):
            let visible = changesOnly ? entries.filter { $0.change != .unchanged } : entries
            if visible.isEmpty {
                lines.append("(no semantic JSON differences)")
            } else {
                for entry in visible {
                    switch entry.change {
                    case .unchanged:
                        lines.append("  \(entry.path): \(entry.leftValue ?? "")")
                    case .added:
                        lines.append("+ \(entry.path): \(entry.rightValue ?? "")")
                    case .removed:
                        lines.append("- \(entry.path): \(entry.leftValue ?? "")")
                    case .modified:
                        lines.append("~ \(entry.path): \(entry.leftValue ?? "") -> \(entry.rightValue ?? "")")
                    }
                }
            }
            if isTruncated {
                lines.append("... (diff output truncated due to payload size)")
            }

        case let .lineDiff(rows):
            let visible = changesOnly ? rows.filter { $0.kind != .unchanged } : rows
            if visible.isEmpty {
                lines.append("(no line differences)")
            } else {
                for row in visible {
                    switch row.kind {
                    case .unchanged:
                        lines.append("  \(row.text)")
                    case .removed:
                        lines.append("- \(row.text)")
                    case .added:
                        lines.append("+ \(row.text)")
                    }
                }
            }
        }
        return lines.joined(separator: "\n")
    }
}

public enum LogNoteDiffEngine {
    public static let maxSemanticEntries = 10_000

    public static func diff(
        left: LogNoteEntry,
        right: LogNoteEntry,
        leftContent: LogNoteStructuredContent? = nil,
        rightContent: LogNoteStructuredContent? = nil
    ) -> LogNoteDiffResult {
        let resolvedLeft = leftContent ?? LogNoteStructuredContent.parse(left.message)
        let resolvedRight = rightContent ?? LogNoteStructuredContent.parse(right.message)

        if let leftParsed = resolvedLeft?.parsed, leftParsed.kind == .json,
           let rightParsed = resolvedRight?.parsed, rightParsed.kind == .json,
           let leftValue = JSONDiffValue.parse(from: leftParsed.rawPayload, expandNestedJSON: left.expandNestedJSON),
           let rightValue = JSONDiffValue.parse(from: rightParsed.rawPayload, expandNestedJSON: right.expandNestedJSON) {
            let (entries, truncated) = diffJSON(left: leftValue, right: rightValue)
            return LogNoteDiffResult(
                leftNoteID: left.id,
                rightNoteID: right.id,
                payload: .semanticJSON(entries: entries, isTruncated: truncated)
            )
        }

        let leftText = formattedTextForDiff(note: left, content: resolvedLeft)
        let rightText = formattedTextForDiff(note: right, content: resolvedRight)
        let rows = diffLines(leftText: leftText, rightText: rightText)
        return LogNoteDiffResult(
            leftNoteID: left.id,
            rightNoteID: right.id,
            payload: .lineDiff(rows: rows)
        )
    }

    public static func diffJSON(
        left: JSONDiffValue,
        right: JSONDiffValue,
        maxEntries: Int = maxSemanticEntries
    ) -> (entries: [JSONDiffEntry], isTruncated: Bool) {
        var entries: [JSONDiffEntry] = []
        var truncated = false

        func appendEntry(_ entry: JSONDiffEntry) -> Bool {
            if entries.count >= maxEntries {
                truncated = true
                return false
            }
            entries.append(entry)
            return true
        }

        func walk(path: String, lhs: JSONDiffValue, rhs: JSONDiffValue) {
            if truncated { return }
            if lhs == rhs {
                _ = appendEntry(JSONDiffEntry(
                    path: path,
                    change: .unchanged,
                    leftValue: lhs.displayString,
                    rightValue: rhs.displayString
                ))
                return
            }

            switch (lhs, rhs) {
            case let (.object(leftDict), .object(rightDict)):
                let allKeys = Set(leftDict.keys).union(rightDict.keys).sorted()
                for key in allKeys {
                    if truncated { return }
                    let childPath = appendKeyPath(base: path, key: key)
                    switch (leftDict[key], rightDict[key]) {
                    case let (.some(lVal), .some(rVal)):
                        walk(path: childPath, lhs: lVal, rhs: rVal)
                    case let (.some(lVal), .none):
                        _ = appendEntry(JSONDiffEntry(path: childPath, change: .removed, leftValue: lVal.displayString))
                    case let (.none, .some(rVal)):
                        _ = appendEntry(JSONDiffEntry(path: childPath, change: .added, rightValue: rVal.displayString))
                    case (.none, .none):
                        break
                    }
                }

            case let (.array(leftArr), .array(rightArr)):
                let count = max(leftArr.count, rightArr.count)
                for idx in 0..<count {
                    if truncated { return }
                    let childPath = "\(path)[\(idx)]"
                    if idx < leftArr.count && idx < rightArr.count {
                        walk(path: childPath, lhs: leftArr[idx], rhs: rightArr[idx])
                    } else if idx < leftArr.count {
                        _ = appendEntry(JSONDiffEntry(path: childPath, change: .removed, leftValue: leftArr[idx].displayString))
                    } else {
                        _ = appendEntry(JSONDiffEntry(path: childPath, change: .added, rightValue: rightArr[idx].displayString))
                    }
                }

            default:
                _ = appendEntry(JSONDiffEntry(
                    path: path,
                    change: .modified,
                    leftValue: lhs.displayString,
                    rightValue: rhs.displayString
                ))
            }
        }

        walk(path: "$", lhs: left, rhs: right)
        return (entries, truncated)
    }

    public static func diffLines(leftText: String, rightText: String) -> [LineDiffRow] {
        let leftLines = leftText.components(separatedBy: "\n")
        let rightLines = rightText.components(separatedBy: "\n")
        let difference = rightLines.difference(from: leftLines)

        var removedOffsets = Set<Int>()
        var insertedByOffset: [Int: String] = [:]

        for change in difference {
            switch change {
            case let .remove(offset, _, _):
                removedOffsets.insert(offset)
            case let .insert(offset, element, _):
                insertedByOffset[offset] = element
            }
        }

        var rows: [LineDiffRow] = []
        var leftIdx = 0
        var rightIdx = 0
        var rowID = 0

        while leftIdx < leftLines.count || rightIdx < rightLines.count {
            if leftIdx < leftLines.count && removedOffsets.contains(leftIdx) {
                rows.append(LineDiffRow(
                    id: rowID,
                    kind: .removed,
                    leftLineNumber: leftIdx + 1,
                    rightLineNumber: nil,
                    text: leftLines[leftIdx]
                ))
                rowID += 1
                leftIdx += 1
            } else if rightIdx < rightLines.count, let inserted = insertedByOffset[rightIdx] {
                rows.append(LineDiffRow(
                    id: rowID,
                    kind: .added,
                    leftLineNumber: nil,
                    rightLineNumber: rightIdx + 1,
                    text: inserted
                ))
                rowID += 1
                rightIdx += 1
            } else if leftIdx < leftLines.count && rightIdx < rightLines.count {
                rows.append(LineDiffRow(
                    id: rowID,
                    kind: .unchanged,
                    leftLineNumber: leftIdx + 1,
                    rightLineNumber: rightIdx + 1,
                    text: leftLines[leftIdx]
                ))
                rowID += 1
                leftIdx += 1
                rightIdx += 1
            } else if leftIdx < leftLines.count {
                rows.append(LineDiffRow(
                    id: rowID,
                    kind: .removed,
                    leftLineNumber: leftIdx + 1,
                    rightLineNumber: nil,
                    text: leftLines[leftIdx]
                ))
                rowID += 1
                leftIdx += 1
            } else if rightIdx < rightLines.count {
                rows.append(LineDiffRow(
                    id: rowID,
                    kind: .added,
                    leftLineNumber: nil,
                    rightLineNumber: rightIdx + 1,
                    text: rightLines[rightIdx]
                ))
                rowID += 1
                rightIdx += 1
            }
        }

        return rows
    }

    private static func formattedTextForDiff(
        note: LogNoteEntry,
        content: LogNoteStructuredContent?
    ) -> String {
        guard let content else { return note.message }
        if note.expandNestedJSON, let nested = content.nestedJSON?.formatted {
            return nested
        }
        return content.parsed.formattedPayload
    }

    private static func appendKeyPath(base: String, key: String) -> String {
        if let first = key.first,
           first.isASCII && (first.isLetter || first == "_"),
           key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) {
            return "\(base).\(key)"
        }
        let escaped = key.replacingOccurrences(of: "\"", with: "\\\"")
        return "\(base)[\"\(escaped)\"]"
    }
}
