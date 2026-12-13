# Design

## Context

See [proposal.md](proposal.md) for motivation and [specs/console-log-notes-tab/spec.md](specs/console-log-notes-tab/spec.md) for behavioral requirements.

In the current Desktop Console:
- `ProcessConsoleWindowView.detailView` renders one of four mutually exclusive views based on `RuntimeStore.selectedConsoleItems`, `selectedConsoleTarget`, and `selectedSavedProcessState`, with no detail-level tab switcher.
- Live logs render primarily through the AppKit `LogViewport` -> `PagedLogView` -> `NativeLogCell` pipeline (with a SwiftUI fallback `ConsoleLogRowView` controlled by `DEVBAR_LOG_VIEW=swift` and also hosted by `NativeLogCell` when an inline structured row is expanded).
- `NativeLogCell` truncates collapsed display messages at 2,000 characters and caches structured badges/payloads in `LogDecorations`, which is keyed by live session `sequence` and evicts entries via `expire(before:)` as the ring buffer rolls over or targets switch.
- `LogStructuredContentParser` already provides full-line and embedded JSON/SQL detection, SQL clause formatting, syntax tokens (`StructuredToken`), recursive `EmbeddedStructuredField` extraction (`.json` and `.sql`), and `formatJSONWithExpandedNestedStrings(_:maxDepth:)`.

## Goals / Non-Goals

**Goals:**
- Keep Notes completely decoupled from `ProcessLogService`, `LogRingBuffer`, `LogProjectionWorker`, and `LogDecorations` so saved snippets survive log rollovers, `Clear`, process exit, and sidebar target switches without impacting live stream responsiveness.
- Reuse `LogStructuredContentParser`, `LogSearchHighlighter`, and existing console token/severity/source color helpers to present automatically pretty-printed, syntax-highlighted JSON, nested JSON strings, and extracted SQL fields in native macOS style.
- Support Send to Notes consistently across both the AppKit viewport (`NativeLogCell`, `PagedLogView`) and SwiftUI controls (`ConsoleFilterToolbarView`, `ConsoleLogRowView`).

**Non-Goals:**
- Persisting Notes across application restarts in `AppPreferences` / `PreferencesStore` (Notes are workspace-session scoped in memory, matching live supervised/console buffers).
- Changing or removing existing inline `{JSON}` / `SQL` pills in the `Logs` tab (`enhanced-log-viewer` remains unmodified).
- Adding Notes capture or viewing to the menu bar popover's `LogDrawerView`.

## Decisions

### 1. Detail Tab Switcher Placement and Navigation (`ConsoleDetailTab`)
- Add `public enum ConsoleDetailTab: String, CaseIterable, Equatable, Hashable, Sendable` (`.logs`, `.notes`) and `public var consoleDetailTab: ConsoleDetailTab = .logs` on `RuntimeStore`.
- Place a slim header bar at the top of `ProcessConsoleWindowView.detailView` containing a native segmented `Picker` (`Logs` and `Notes` / `Notes (N)` when `store.logNotes.count > 0`) above a `Divider`.
- **Rationale:** Placing the tab bar above the four `detailView` branches (instead of inside `targetMetadataHeader`) keeps the Notes tab reachable when no process or a stopped saved process is selected, and avoids displaying a single process's PID/Terminate header over Notes collected across multiple targets.
- **Alternative considered:** Embedding the tab picker inside `targetMetadataHeader` / `multiSelectionDetailView`. Rejected because Notes would become unreachable once a process exits or selection is cleared.
- **Navigation rules:**
  - Switching `consoleDetailTab` never mutates `selectedConsoleItems`, `logSession`, filters, or tail pause state.
  - Sending entries to Notes leaves `consoleDetailTab` on `.logs` so users can pin multiple rows uninterrupted while seeing the `Notes` count badge increment.
  - Menu bar popover deep-links (`openConsole(for:)` and `openConsole(for:stack:)`) set `consoleDetailTab = .logs` so clicking "Logs" always reveals the target's log stream.

### 2. Immutable Note Snapshot and Session-Aware Deduplication (`LogNoteEntry`)
- Define `LogNoteEntry: Identifiable, Equatable, Hashable, Sendable` in `ProcessConsoleModels.swift` capturing:
  - Identity & timing: `id: UUID`, `capturedAt: Date` (using `RuntimeStore.dateProvider()`).
  - Immutable log snapshot: `entryTimestamp: Date`, `formattedTimestamp: String`, `source: LogSourceKind`, `severity: LogSeverity`, `subsystem: String?`, `category: String?`, `message: String` (full untruncated message), `targetID: String?`, `serviceLabel: String?` (enriched from `logMetadata.targets` if nil on the `LogEntry`), `serviceColorIndex: Int?`.
  - Inspector state: `annotation: String = ""`, `expandNestedJSON: Bool = true`.
  - Origin fingerprint for duplicate suppression: `sourceSessionID: UUID?`, `sourceClearEpoch: UInt64`, `sourceSequence: UInt64?`.
- **Rationale:** Live `LogEntry.sequence` resets per `ProcessLogService.selectTargets` session and `Clear` reuses sequence space. Matching `(sourceSessionID, sourceClearEpoch, sourceSequence)` prevents accidental duplicate notes from repeated clicks/shortcuts on the same live row, while still allowing distinct log occurrences with identical message text or re-sending an entry after deleting its note.
- **Ordering:** Multi-selected rows are resolved against `displayedLogEntries` in chronological order and appended to `logNotes`.

### 3. Decoupled Structured Parsing & Caching Outside `LogDecorations`
- Define `LogNoteStructuredContent: Equatable, Hashable, Sendable` (containing `parsed: ParsedStructuredLogContent` and `nestedJSON: FormattedStructuredPayload?` where `FormattedStructuredPayload` holds `formatted: String` and `tokens: [StructuredToken]`), constructed via a static helper calling `LogStructuredContentParser.parse(_:)` and `LogStructuredContentParser.formatJSONWithExpandedNestedStrings(_:)`.
- Compute and cache `LogNoteStructuredContent?` per `note.id` asynchronously off the main actor (e.g., `Task.detached` / `LogNoteStructuredCache` actor owned by `RuntimeStore`) rather than using `LogDecorations` (whose sequence keys collide across targets and get evicted on buffer rollover).
- **Rationale:** Even if a user pushes large or numerous JSON/SQL entries from a busy stream, `@MainActor` only copies immutable strings synchronously while parsing and tokenization happen off the main actor and remain cached for the note's lifetime.
- **Alternative considered:** Eagerly calling `LogStructuredContentParser.parse` synchronously inside `sendLogEntriesToNotes`. Rejected because multi-row selection of large JSON payloads could cause a brief frame hitch on the live stream.

### 4. Notes Inspector Layout and Multi-Payload Rendering (`ConsoleLogNotesView`)
- Each note card (`ConsoleLogNoteCardView`) presents:
  - Header metadata (timestamp, service badge, source badge, severity label, subsystem/category, structured pills, `Copy Full Line`, `Delete`).
  - Inline editable annotation field bound via `store.updateLogNoteAnnotation(id:annotation:)`.
  - When `LogNoteStructuredContent` is present:
    - Primary formatted JSON or SQL block expanded automatically, syntax-colored via `consoleStructuredTokenColor(_:)` and `LogSearchHighlighter.highlightedStructuredString(...)`, inside a bounded-height `ScrollView([.vertical, .horizontal])` on opaque `Color(nsColor: .textBackgroundColor)` with `.textSelection(.enabled)`.
    - When `parsed.kind == .json` and `nestedJSON != nil`, default to expanded nested JSON strings with a toggle (`Expand Nested JSON` / `Raw JSON Strings`) updating `note.expandNestedJSON`, plus `Copy Formatted` (respecting toggle state) and `Copy Raw`.
    - For every item in `parsed.embeddedSQLFields` (all extracted SQL fields, not only `.first`), render an automatically expanded **Embedded SQL (`keyPath`)** section with `Copy Formatted` and `Copy Raw` actions.
    - When the raw message includes surrounding non-structured text (or while async parsing completes), show the raw monospaced message cleanly above/below.
  - When no structured payload exists, render the full untruncated monospaced message with text selection and `Copy Raw` / `Copy Full Line`.
- **Rationale:** Showing all extracted embedded SQL sections alongside JSON and defaulting nested JSON expansion eliminates repeated mode toggling in the Notes inspector, while keeping inline `ConsoleExpandedStructuredBlockView` untouched.

### 5. Dual-Renderer Send-to-Notes Actions and Isolated Notes Search
- **Context Menu & Shortcut Parity:**
  - Add `"Send to Notes"` (or `"Send \(count) Selected to Notes"` when `selectedLogEntryIDs` has >1 items and includes the clicked row) to both `NativeLogCell.menu(for:)` and `ConsoleLogRowView.contextMenu`, using `entrySequenceOverride = store.selectedLogEntryIDs.contains(entry.sequence) ? nil : entry.sequence`.
  - Add a `"Send to Notes"` button in `ConsoleFilterToolbarView` (disabled when `selectedLogEntryIDs.isEmpty`) with `.keyboardShortcut("n", modifiers: [.command, .shift])` (disabled when `consoleDetailTab != .logs` or selection is empty).
  - Handle `Cmd+Shift+N` in `PagedLogView.performKeyEquivalent(with:)` when `PagedLogView` or its `LogDocument` is first responder and `!state.selection.isEmpty`, returning `true` to prevent double execution with the SwiftUI shortcut.
- **Isolated Notes Search:**
  - Store `notesSearchQuery: String` independently on `RuntimeStore` and filter notes against `message`, `serviceLabel`, `source.displayName`, `subsystem`, `category`, `annotation`, and cached formatted payloads (`parsed.formattedPayload`, `nestedJSON?.formatted`, and `embeddedSQLFields`), highlighting matches via `LogSearchHighlighter` without ever scheduling `LogProjectionWorker`.

## Risks / Trade-offs

- **Bulk push of many large JSON rows** → Synchronously capture `LogNoteEntry` snapshots and defer `LogStructuredContentParser` work off-main-actor per note ID, rendering cards inside `LazyVStack` with bounded-height scrollable code blocks so neither `Logs` nor `Notes` stalls.
- **First-click Copy Formatted before async cache warms** → Have clipboard helpers fall back to computing `LogNoteStructuredContent.parse(note.message)` on a detached task inside `store.copyPrepared` if not yet cached, guaranteeing `Copy Formatted` always succeeds immediately.
- **Shortcut collisions or double triggers between AppKit and SwiftUI** → Use `Cmd+Shift+N` (unused in DevBar's single-window `Window` scene) and return `true` from `PagedLogView.performKeyEquivalent` only when the log viewport owns first responder.
