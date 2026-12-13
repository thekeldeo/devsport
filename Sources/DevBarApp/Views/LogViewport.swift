import AppKit
import SwiftUI
import DevBarCore

struct LogViewport: NSViewRepresentable {
    static let enabled = ProcessInfo.processInfo.environment["DEVBAR_LOG_VIEW"] != "swift"
    let store: RuntimeStore
    let sessionID: UUID?
    let entries: LogRows
    let showService: Bool
    let query: String
    let active: LogSearchMatchLocation?
    let selection: Set<UInt64>
    let expanded: [UInt64: StructuredLogExpandedMode]
    let paused: Bool
    let findToken: Int

    func makeNSView(context: Context) -> PagedLogView { PagedLogView(self) }
    func updateNSView(_ view: PagedLogView, context: Context) { view.apply(self) }

    func row(_ entry: LogEntry) -> ConsoleLogRowView {
        let id = entry.sequence
        let match = active?.entrySequence == id ? active : nil
        return ConsoleLogRowView(entry: entry, showServiceBadge: showService,
            isSelected: selection.contains(id), isExpanded: expanded[id] != nil,
            expandedMode: expanded[id] ?? .primary, searchQuery: query,
            activeMessageMatch: match?.isStructuredBlock == false ? match?.matchIndexInSegment : nil,
            activeStructuredMatch: match?.isStructuredBlock == true ? match?.matchIndexInSegment : nil,
            store: store, onSelect: { [weak store] in
                let flags = NSEvent.modifierFlags
                store?.selectLogEntry(id, isCommandPressed: flags.contains(.command), isShiftPressed: flags.contains(.shift))
            })
    }
}
