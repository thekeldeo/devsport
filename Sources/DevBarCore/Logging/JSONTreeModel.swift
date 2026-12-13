import CoreFoundation
import Foundation

public enum JSONTreeNodeValueKind: String, Equatable, Hashable, Sendable {
    case object
    case array
    case string
    case number
    case bool
    case null
}

public struct JSONTreeNode: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { jsonPath }
    public var key: String
    public var jsonPath: String
    public var kind: JSONTreeNodeValueKind
    public var displayValue: String
    public var copyValue: String
    public var childCount: Int
    public var children: [JSONTreeNode]

    public var isContainer: Bool {
        kind == .object || kind == .array
    }

    public init(
        key: String,
        jsonPath: String,
        kind: JSONTreeNodeValueKind,
        displayValue: String,
        copyValue: String,
        childCount: Int = 0,
        children: [JSONTreeNode] = []
    ) {
        self.key = key
        self.jsonPath = jsonPath
        self.kind = kind
        self.displayValue = displayValue
        self.copyValue = copyValue
        self.childCount = childCount
        self.children = children
    }
}

public enum JSONTreeBuilder {
    public static func build(
        from rawJSON: String,
        expandNestedJSON: Bool = true,
        maxDepth: Int = 12
    ) -> JSONTreeNode? {
        guard let data = rawJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        return makeNode(
            key: "$",
            jsonPath: "$",
            value: object,
            expandNestedJSON: expandNestedJSON,
            depth: 0,
            maxDepth: maxDepth
        )
    }

    private static func makeNode(
        key: String,
        jsonPath: String,
        value: Any,
        expandNestedJSON: Bool,
        depth: Int,
        maxDepth: Int
    ) -> JSONTreeNode {
        if expandNestedJSON, depth < maxDepth, let str = value as? String, str.count <= 100_000 {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if ((trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))),
               let data = trimmed.data(using: .utf8),
               let nested = try? JSONSerialization.jsonObject(with: data, options: []),
               JSONSerialization.isValidJSONObject(nested) {
                return makeNode(
                    key: key,
                    jsonPath: jsonPath,
                    value: nested,
                    expandNestedJSON: expandNestedJSON,
                    depth: depth + 1,
                    maxDepth: maxDepth
                )
            }
        }

        if let dict = value as? [String: Any] {
            let sortedKeys = dict.keys.sorted()
            let children = sortedKeys.compactMap { childKey -> JSONTreeNode? in
                guard let childValue = dict[childKey] else { return nil }
                return makeNode(
                    key: childKey,
                    jsonPath: appendKeyPath(base: jsonPath, key: childKey),
                    value: childValue,
                    expandNestedJSON: expandNestedJSON,
                    depth: depth + 1,
                    maxDepth: maxDepth
                )
            }
            let count = children.count
            return JSONTreeNode(
                key: key,
                jsonPath: jsonPath,
                kind: .object,
                displayValue: count == 1 ? "{1 key}" : "{\(count) keys}",
                copyValue: prettyPrintContainer(dict) ?? "{}",
                childCount: count,
                children: children
            )
        }

        if let array = value as? [Any] {
            let children = array.enumerated().map { idx, element in
                makeNode(
                    key: "[\(idx)]",
                    jsonPath: "\(jsonPath)[\(idx)]",
                    value: element,
                    expandNestedJSON: expandNestedJSON,
                    depth: depth + 1,
                    maxDepth: maxDepth
                )
            }
            let count = children.count
            return JSONTreeNode(
                key: key,
                jsonPath: jsonPath,
                kind: .array,
                displayValue: count == 1 ? "[1 item]" : "[\(count) items]",
                copyValue: prettyPrintContainer(array) ?? "[]",
                childCount: count,
                children: children
            )
        }

        if value is NSNull {
            return JSONTreeNode(
                key: key,
                jsonPath: jsonPath,
                kind: .null,
                displayValue: "null",
                copyValue: "null"
            )
        }

        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                let text = number.boolValue ? "true" : "false"
                return JSONTreeNode(
                    key: key,
                    jsonPath: jsonPath,
                    kind: .bool,
                    displayValue: text,
                    copyValue: text
                )
            }
            let text = number.stringValue
            return JSONTreeNode(
                key: key,
                jsonPath: jsonPath,
                kind: .number,
                displayValue: text,
                copyValue: text
            )
        }

        if let boolVal = value as? Bool {
            let text = boolVal ? "true" : "false"
            return JSONTreeNode(
                key: key,
                jsonPath: jsonPath,
                kind: .bool,
                displayValue: text,
                copyValue: text
            )
        }

        if let strVal = value as? String {
            return JSONTreeNode(
                key: key,
                jsonPath: jsonPath,
                kind: .string,
                displayValue: "\"\(strVal)\"",
                copyValue: strVal
            )
        }

        let fallback = String(describing: value)
        return JSONTreeNode(
            key: key,
            jsonPath: jsonPath,
            kind: .string,
            displayValue: "\"\(fallback)\"",
            copyValue: fallback
        )
    }

    private static func appendKeyPath(base: String, key: String) -> String {
        if isSimpleIdentifier(key) {
            return "\(base).\(key)"
        }
        let escaped = key.replacingOccurrences(of: "\"", with: "\\\"")
        return "\(base)[\"\(escaped)\"]"
    }

    private static func isSimpleIdentifier(_ key: String) -> Bool {
        guard let first = key.first, first.isASCII && (first.isLetter || first == "_") else {
            return false
        }
        return key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    private static func prettyPrintContainer(_ object: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(
                  withJSONObject: object,
                  options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
              ) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}
