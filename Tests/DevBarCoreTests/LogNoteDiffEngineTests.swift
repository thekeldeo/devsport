import Foundation
import Testing
@testable import DevBarCore

@Test func logNoteDiffEngineIgnoresKeyOrderAndDetectsNestedChangesAndBoolVsNumber() {
    let ts = Date(timeIntervalSince1970: 1_700_000_000)

    // Identical keys in different order -> zero semantic differences
    let leftOrder = LogNoteEntry(entryTimestamp: ts, source: .supervised, message: #"{"b":2,"a":{"y":true,"x":1}}"#)
    let rightOrder = LogNoteEntry(entryTimestamp: ts, source: .supervised, message: #"{"a":{"x":1,"y":true},"b":2}"#)
    let orderDiff = LogNoteDiffEngine.diff(left: leftOrder, right: rightOrder)
    #expect(orderDiff.isIdentical)
    #expect(orderDiff.changeCount == 0)

    // Bool vs Number (`true` != `1`), added, removed, modified
    let left = LogNoteEntry(
        entryTimestamp: ts,
        source: .supervised,
        message: #"{"user":{"role":"member","legacy":true},"items":[{"price":10},{"price":20}],"flag":1}"#
    )
    let right = LogNoteEntry(
        entryTimestamp: ts,
        source: .supervised,
        message: #"{"user":{"role":"admin","verified":true},"items":[{"price":10},{"price":25}],"flag":true}"#
    )
    let diff = LogNoteDiffEngine.diff(left: left, right: right)
    guard case let .semanticJSON(entries, truncated) = diff.payload else {
        Issue.record("Expected semantic JSON diff")
        return
    }
    #expect(!truncated)
    #expect(entries.contains { $0.path == "$.user.role" && $0.change == .modified && $0.leftValue == "\"member\"" && $0.rightValue == "\"admin\"" })
    #expect(entries.contains { $0.path == "$.user.legacy" && $0.change == .removed })
    #expect(entries.contains { $0.path == "$.user.verified" && $0.change == .added && $0.rightValue == "true" })
    #expect(entries.contains { $0.path == "$.items[1].price" && $0.change == .modified && $0.leftValue == "20" && $0.rightValue == "25" })
    #expect(entries.contains { $0.path == "$.flag" && $0.change == .modified && $0.leftValue == "1" && $0.rightValue == "true" })
    #expect(entries.contains { $0.path == "$.items[0]" && $0.change == .unchanged })

    let summary = diff.formattedSummary(leftLabel: "Before", rightLabel: "After", changesOnly: true)
    #expect(summary.contains("~ $.user.role: \"member\" -> \"admin\""))
    #expect(!summary.contains("$.items[0]"))
}

@Test func logNoteDiffEngineRespectsNestedJSONExpansionAndLineDiffsSQLAndPlain() {
    let ts = Date(timeIntervalSince1970: 1_700_000_000)

    // Nested JSON expanded comparison
    let n1 = LogNoteEntry(entryTimestamp: ts, source: .supervised, message: #"{"payload":"{\"a\":1,\"b\":2}"}"#, expandNestedJSON: true)
    let n2 = LogNoteEntry(entryTimestamp: ts, source: .supervised, message: #"{"payload":"{\"b\":3,\"a\":1}"}"#, expandNestedJSON: true)
    let expandedDiff = LogNoteDiffEngine.diff(left: n1, right: n2)
    guard case let .semanticJSON(entries, _) = expandedDiff.payload else {
        Issue.record("Expected semantic JSON diff")
        return
    }
    #expect(entries.contains { $0.path == "$.payload.b" && $0.change == .modified && $0.leftValue == "2" && $0.rightValue == "3" })
    #expect(!entries.contains { $0.path == "$.payload.a" && $0.change != .unchanged })

    // SQL line-level diff
    let sql1 = LogNoteEntry(entryTimestamp: ts, source: .supervised, message: "SELECT id, name FROM users WHERE active = true")
    let sql2 = LogNoteEntry(entryTimestamp: ts, source: .supervised, message: "SELECT id, email FROM users WHERE active = false")
    let sqlDiff = LogNoteDiffEngine.diff(left: sql1, right: sql2)
    guard case let .lineDiff(rows) = sqlDiff.payload else {
        Issue.record("Expected line diff for SQL")
        return
    }
    #expect(rows.contains { $0.kind == .removed && $0.text.contains("SELECT id, name") })
    #expect(rows.contains { $0.kind == .added && $0.text.contains("SELECT id, email") })
    #expect(rows.contains { $0.kind == .unchanged && $0.text == "FROM users" })

    // Heterogeneous JSON vs Plain falls back to line diff
    let jsonNote = LogNoteEntry(entryTimestamp: ts, source: .supervised, message: #"{"ok":true}"#)
    let plainNote = LogNoteEntry(entryTimestamp: ts, source: .supervised, message: "plain error")
    let mixedDiff = LogNoteDiffEngine.diff(left: jsonNote, right: plainNote)
    if case .lineDiff = mixedDiff.payload {
        #expect(mixedDiff.changeCount > 0)
    } else {
        Issue.record("Expected line diff fallback for mixed note types")
    }
}
