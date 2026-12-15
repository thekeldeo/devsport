import Foundation
import Testing
@testable import DevBarCore

@Test func logTextSelectionNormalizesForwardAndReverseEndpoints() {
    let p1 = LogTextPoint(sequence: 10, charOffset: 5)
    let p2 = LogTextPoint(sequence: 12, charOffset: 3)

    let forward = LogTextSelection(anchor: p1, head: p2)
    #expect(forward.normalized.start == p1)
    #expect(forward.normalized.end == p2)

    let backward = LogTextSelection(anchor: p2, head: p1)
    #expect(backward.normalized.start == p1)
    #expect(backward.normalized.end == p2)

    let sameLineBackward = LogTextSelection(
        anchor: LogTextPoint(sequence: 10, charOffset: 12),
        head: LogTextPoint(sequence: 10, charOffset: 4)
    )
    #expect(sameLineBackward.normalized.start.charOffset == 4)
    #expect(sameLineBackward.normalized.end.charOffset == 12)
    #expect(sameLineBackward.characterRange(forSequence: 10, textLength: 20) == NSRange(location: 4, length: 8))

    let empty = LogTextSelection(anchor: p1, head: p1)
    #expect(empty.isEmpty)
    #expect(empty.characterRange(forSequence: 10, textLength: 20) == nil)
}

@Test func logTextSelectionCharacterRangeAndMultiLineTextExtraction() {
    let entries = [
        LogEntry(sequence: 1, source: .supervised, severity: .info, message: "hello world"),
        LogEntry(sequence: 2, source: .supervised, severity: .info, message: "middle line"),
        LogEntry(sequence: 3, source: .supervised, severity: .error, message: "trailing error"),
        LogEntry(sequence: 4, source: .supervised, severity: .info, message: "outside")
    ]

    let selection = LogTextSelection(
        anchor: LogTextPoint(sequence: 3, charOffset: 8),
        head: LogTextPoint(sequence: 1, charOffset: 6)
    )

    #expect(selection.characterRange(forSequence: 1, textLength: 11) == NSRange(location: 6, length: 5))
    #expect(selection.characterRange(forSequence: 2, textLength: 11) == NSRange(location: 0, length: 11))
    #expect(selection.characterRange(forSequence: 3, textLength: 14) == NSRange(location: 0, length: 8))
    #expect(selection.characterRange(forSequence: 4, textLength: 7) == nil)

    let extracted = selection.extractText(from: entries)
    #expect(extracted == "world\nmiddle line\ntrailing")

    // Single-line slice
    let singleLine = LogTextSelection(
        anchor: LogTextPoint(sequence: 2, charOffset: 0),
        head: LogTextPoint(sequence: 2, charOffset: 6)
    )
    #expect(singleLine.extractText(from: entries) == "middle")
}
