# Design

## Context

See [proposal.md](proposal.md) for motivation and the five delta specifications under `specs/` for normative behavioral requirements:
- [console-notes-ai-export](specs/console-notes-ai-export/spec.md)
- [console-notes-diff](specs/console-notes-diff/spec.md)
- [console-notes-deep-inspection](specs/console-notes-deep-inspection/spec.md)
- [console-notes-timeline-and-context](specs/console-notes-timeline-and-context/spec.md)
- [console-notes-scratchpad-and-persistence](specs/console-notes-scratchpad-and-persistence/spec.md)

Current codebase state (following `add-log-notes-tab`):
- `LogNoteEntry` and `LogNoteStructuredContent` live in `Sources/DevBarCore/Models/ProcessConsoleModels.swift`. `LogNoteEntry` is currently in-memory only (not `Codable`) and supports only log-captured entries.
- `RuntimeStore` owns `logNotes`, `notesSearchQuery`, and `logNoteStructuredCache` (prepared off-main-actor via `Task.detached`), completely isolated from `LogProjectionWorker` and `LogDecorations`.
- `AILogExportService` (`Sources/DevBarCore/Tools/AILogExportService.swift`) formats Markdown bundles, writes `0600` temp files, discovers installed AI CLIs (`claude`, `codex`, `gemini`, `opencode`), and launches them in the user's preferred terminal via `ExternalToolService` with clipboard fallback.
- `ExternalToolService` (`Sources/DevBarCore/Tools/ExternalToolService.swift`) discovers installed IDEs and terminals and launches workspaces, but does not yet expose a file-at-line IDE opening method.
- `PagedLogView` already supports programmatic scroll-to-sequence via `searchScrollTargetSequence` and `searchScrollRequestToken`.

## Goals / Non-Goals

**Goals:**
- Keep all Notes parsing, SQL parameter binding, developer value decoding, JSON tree construction, and diff computation off `@MainActor` (or pure value transforms invoked asynchronously) so Notes never stalls the live log stream or UI responsiveness.
- Persist Notes cleanly across restarts in a dedicated versioned JSON file under Application Support without bloating `AppPreferences` / `UserDefaults`.
- Reuse `AILogExportService`, `ExternalToolService`, `LogStructuredContentParser`, and `LogSearchHighlighter` instead of duplicating terminal launching, IDE discovery, or syntax tokenization.
- Preserve complete isolation between Notes filters/search/state and live Logs filters/projection/ring buffer, while providing explicit bridges (`Send with Context`, `Jump to Log`).

**Non-Goals:**
- Cloud sync, team sharing, or external database storage for Notes (strictly local single-machine JSON file storage).
- Executing SQL queries directly against local databases from Notes (Notes only generates runnable SQL for safe review/copy).
- Modifying `enhanced-log-viewer` inline log-stream parsing or `LogDrawerView` in the menu bar popover.
- Supporting 3-way merge or arbitrary N-way diffing (comparison is intentionally 2-note left/right).

## Decisions

### 1. Extended `Codable` `LogNoteEntry` and Dedicated `LogNotesStore` Persistence
- Extend `LogNoteEntry` with `Codable` conformance and backward-compatible defaults:
  - `origin: LogNoteOriginKind = .logEntry` (`.logEntry` | `.scratchpad`)
  - `title: String? = nil`
  - `tags: [String] = []`
  - `isCollapsed: Bool = false`
  - `contextLines: [LogNoteContextLine] = []` (captures `{ id, formattedTimestamp, serviceLabel, source, severity, message, isPrimary }`)
  - `workingDirectory: String? = nil` (resolved from the source log target at capture time for relative stack-trace paths and AI CLI working directory)
- Exclude transient live-buffer pointers (`sourceSessionID`, `sourceClearEpoch`, `sourceSequence`) from persisted `CodingKeys` (defaulting to `nil`/`0`/`nil` on decode) so notes restored across launches never collide with a new session's sequence numbers.
- Introduce `LogNotesPersisting: Sendable` and `LogNotesStore` in `Sources/DevBarCore/Persistence/LogNotesStore.swift`, writing a versioned envelope (`PersistedLogNotesEnvelope { version: Int = 1, notes: [LogNoteEntry] }`) atomically to `~/Library/Application Support/DevBar/console-notes-v1.json` (and supporting `.jsonFile(URL)` / `.inMemory` backings for isolated unit tests).
- Debounce persistence writes (`~300ms`) during continuous typing (annotations, scratchpad body edits) while flushing immediately on structural mutations (`send`, `create`, `delete`, `clear`, `tags`, `collapse`), plus exposing a testable `flushLogNotesPersistence()` hook.
- **Rationale:** Storing multi-kilobyte JSON/SQL payloads and context snapshots in `PreferencesStore` (`UserDefaults`) would degrade preference writes and violate `UserDefaults` size guidelines. A dedicated atomic JSON file keeps startup fast, isolates corruption recovery, and keeps `RuntimeStore` tests deterministic via dependency injection.
- **Alternative considered:** Embedding `logNotes` inside `AppPreferences`. Rejected due to payload size bloat and unnecessary coupling with settings persistence.

### 2. Unified Off-Main-Actor Note Analysis Pipeline (`LogNoteStructuredContent` + `LogNoteDeveloperInsights`)
- Extend `LogNoteStructuredCache` to prepare a single `LogNotePreparedAnalysis` value per note `UUID` off `@MainActor`:
  - `structured: LogNoteStructuredContent?` (existing `parsed`, `nestedJSON`, plus `runnableSQL: String?` and per-embedded-field `embeddedRunnableSQL: [Int: String]`)
  - `insights: LogNoteDeveloperInsights` (`jwts: [DecodedJWTInsight]`, `epochs: [DecodedEpochInsight]`, `urls: [DecodedURLInsight]`, `sourceLocations: [SourceFileLocationInsight]`)
- **SQL Parameter Binding (`Sources/DevBarCore/Logging/SQLParameterBinder.swift`):**
  - Parse sibling parameter fields (`params`, `parameters`, `bindings`, `args`, `arguments`, `values`, `binds`, `bindParams`) from the same JSON object (or direct parent object when SQL lives inside a nested object) or inline trailing log patterns (`params=[...]`, `bindings=[...]`).
  - Use a quote- and comment-aware SQL scanner so placeholders (`$1`, `?`, `:name`, `@name`, `$name`) inside single-quoted strings, double-quoted identifiers, or `--`/`/* */` comments are never substituted.
  - Format bound values safely (single-quoted strings with `'` escaped as `''`, numeric/boolean literals, `NULL`, JSON-stringified collections). Return `nil` if no placeholders match or any required placeholder lacks a binding.
- **Inline Developer Value Decoders (`Sources/DevBarCore/Logging/LogNoteValueDecoder.swift`):**
  - Enforce bounded scanning (cap per-field scan size at 256 KB and cap extracted insights at 8 per category) so giant blobs remain fast.
  - **JWT:** Detect 3-part base64url tokens (`eyJ... . ... . ...`), decode header and payload JSON objects, pretty-print both, extract `iat`/`exp`/`nbf`, and compute expiry status against the current clock.
  - **Unix Epochs:** Detect 10-digit seconds (`1_000_000_000...4_102_444_800`) and 13-digit milliseconds (`1_000_000_000_000...4_102_444_800_000`) only when associated with timestamp-like JSON keys (`time`, `ts`, `timestamp`, `at`, `date`, `exp`, `iat`, `nbf`, `created`, `updated`, `since`, `until`, `deadline`) or explicit `key=epoch` log pairs to avoid false positives on user IDs or counters.
  - **URL Query Parameters:** Parse `http://` and `https://` URLs with `?` queries via `URLComponents` into base URL + percent-decoded `(name, value)` pairs.
  - **Stack-Trace Source Locations:** Extract absolute and relative `path:line` / `path:line:col` and Python `File "path", line N` references, resolving relative paths against `note.workingDirectory`, and filtering to paths that exist on disk via an injectable file-existence predicate.
- **Interactive JSON Tree & Height Expansion (`Sources/DevBarCore/Logging/JSONTreeModel.swift`):**
  - Build a lightweight `JSONTreeNode` hierarchy lazily on demand when the user toggles a JSON note card from **Formatted** to **Tree** view (preserving memory for notes never opened in Tree mode). Each node carries its canonical JSONPath (`$`, `$.user.id`, `$.items[0]`), value preview, child count, and formatted value for one-click **Copy Path** and **Copy Value**.
  - Keep **Expand Height** / **Compact Height** as transient per-card UI state (default compact ~14 lines, expanded full content height) so large payloads stay scannable by default without mutating persisted files.
- **Alternative considered:** Computing JWT/epoch/URL/JSON tree synchronously inside SwiftUI `body`. Rejected because re-rendering on search keystrokes or scroll would cause main-thread hitches on large payloads.

### 3. Opening Stack-Trace Files at Line in Preferred IDE (`ExternalToolService`)
- Extend `ExternalToolLaunching` with `func openFile(filePath: String, line: Int?, column: Int?, with tool: ExternalToolApp?) throws` (providing a default implementation in a protocol extension that delegates to `openWorkspace` or `NSWorkspace` if not overridden, preserving compatibility with existing test mocks).
- Implement `ExternalToolService.buildFileOpenSpec(filePath:line:column:tool:)` with deterministic IDE-specific CLI/URL handling:
  - VS Code / Cursor / Windsurf / Antigravity: invoke bundled CLI (`Contents/Resources/app/bin/{code,cursor,windsurf,antigravity}`) with `--goto path:line:col` when executable exists, else `/usr/bin/open -a <appBundlePath> <filePath>`.
  - Zed: invoke `Contents/MacOS/cli path:line:col` when executable exists, else `/usr/bin/open -a <appBundlePath> <filePath>`.
  - Sublime Text: invoke `Contents/SharedSupport/bin/subl path:line:col` when executable exists, else `/usr/bin/open -a <appBundlePath> <filePath>`.
  - Xcode: `/usr/bin/xed --line <line> <filePath>` when `xed` exists and `line != nil`, else `/usr/bin/open -a <appBundlePath> <filePath>`.
  - JetBrains / other IDEs: `/usr/bin/open -a <appBundlePath> --args --line <line> <filePath>` when `line != nil`, else `/usr/bin/open -a <appBundlePath> <filePath>`.
  - When no preferred/installed IDE is found: open with macOS default handler (`NSWorkspace.shared.open(fileURL)`).
- **Rationale:** Matches DevBar's existing testable `LaunchCommandSpec` pattern in `ExternalToolService` so every IDE launch command is unit-tested without spawning GUI apps.

### 4. Semantic JSON & Line-Level Diff Engine (`LogNoteDiffEngine`)
- Implement `Sources/DevBarCore/Logging/LogNoteDiffEngine.swift` as a pure `Sendable` engine supporting:
  - **Typed `JSONDiffValue` decoding** (distinguishing `Bool` vs `Int`/`Double` via `CFGetTypeID` / custom `JSONDecoder` recursive enum so `1` and `true` never compare equal).
  - **Semantic JSON Diff** when both compared notes parse as JSON (honoring each note's `expandNestedJSON` setting by recursively parsing stringified nested JSON objects/arrays before diffing): recursively traverse objects with sorted keys and arrays by index, emitting `[JSONDiffEntry]` (`path`, `change: .unchanged | .added | .removed | .modified`).
  - **Line-Level Diff** when either note is SQL or plain text: diff lines of each note's formatted representation using Swift standard library `Array.difference(from:)` into `[LineDiffRow]` (`.unchanged`, `.removed`, `.added` with left/right line numbers) plus unified diff formatting for clipboard copy.
- Manage comparison selection on `RuntimeStore` (`compareNoteIDs: [UUID]` capped at 2, with `toggleCompareNote(id:)`, `swapComparedNotes()`, `clearNoteComparison()`), automatically pruning deleted or cleared note IDs. Compute the diff asynchronously off `@MainActor` when `compareNoteIDs.count == 2`.
- **Rationale:** Using Swift's built-in `CollectionDifference` plus a lightweight recursive `JSONDiffValue` enum requires zero external Swift packages, handles nested JSON cleanly, and keeps builds fast.

### 5. Notes AI Handoff & Markdown Report Export (`AILogExportService`)
- Extend `AILogExportService` with `AINotesExportContext` (notes, resolved structured content + runnable SQL, active filter summary, exported timestamp) and `formatNotesMarkdownBundle(_:) -> String`.
- Factor shared temp-file writing (`0600` permissions) and terminal/CLI launching in `AILogExportService` into `launch(agent:markdown:workingDirectory:preferredTerminalBundleID:toolLauncher:installedTools:tempDirectory:homeDirectory:clipboardWriter:)` so both `Logs` export and `Notes` export share one tested code path.
- Determine the AI launch working directory from the first non-empty `note.workingDirectory` among exported notes (falling back to the active console target's working directory, then `homeDirectory`).
- Surface `aiExportStatusMessage` in a compact dismissible status bar inside `ConsoleLogNotesView` (mirroring the Logs tab) so users get immediate confirmation or fallback notices.

### 6. Timing Deltas, Surrounding Context (`±5`), and Jump-to-Log Bridge
- **Timing Deltas (`LogNoteTimingFormatter`):**
  - Store `timingBaselineNoteID: UUID?` on `RuntimeStore` (cleared when that note is removed).
  - Compute per-row delta metadata over `filteredLogNotes`:
    - When `timingBaselineNoteID` is set: baseline card shows `Baseline (0ms)`; all other `.logEntry` notes show signed offset vs baseline's `entryTimestamp`.
    - When no baseline is set: each `.logEntry` card after the first `.logEntry` card shows signed offset vs the immediately preceding displayed `.logEntry` card.
    - `.scratchpad` notes omit log-latency deltas unless explicitly pinned as the baseline.
- **Surrounding Context (`±5` lines):**
  - Add `sendLogEntryWithContextToNotes(entrySequence: UInt64, radius: Int = 5)` on `RuntimeStore`.
  - Resolve the index of `entrySequence` in `displayedLogEntries`, capture `max(0, idx - radius)...min(count - 1, idx + radius)` as `[LogNoteContextLine]` with `isPrimary` flagged on the anchor row, and either append a new `LogNoteEntry` or enrich an existing note matching `(sourceSessionID, sourceClearEpoch, sourceSequence)` if it had no context lines yet.
- **Jump to Log:**
  - Expose `canJumpToLiveLog(_ note: LogNoteEntry) -> Bool` verifying `note.origin == .logEntry`, matching `(sourceSessionID, sourceClearEpoch)`, and presence of `sourceSequence` in `displayedLogEntries`.
  - `jumpToLiveLog(for note: LogNoteEntry)` switches `consoleDetailTab = .logs`, sets `isLogTailPaused = true`, sets `selectedLogEntryIDs = [sequence]`, sets `searchScrollTargetSequence = sequence`, and increments `searchScrollRequestToken &+= 1`, leveraging `PagedLogView`'s existing scroll-to-sequence path and SwiftUI `ScrollViewReader` fallback.

### 7. Scratchpad UX, Collapsible Cards, Tags & Facet Filtering
- Add toolbar controls in `ConsoleLogNotesView`:
  - Primary row: `RuntimeSearchField`, visible/total count, **+ New Note**, **Paste**, **Compare** banner (when 1 note selected), **Collapse/Expand All**, **Copy / Export** menu (`Copy as Markdown`, `Copy All Lines`), **Send Notes to AI...** menu, and **Clear Notes**.
  - Compact filter bar (shown whenever notes exist): **Service** menu, **Kind** picker (`All`, `JSON`, `SQL`, `Plain`, `Scratchpad`), **Severity** menu, **Tag** menu, plus **Reset Filters** when any facet filter or search query is active.
- Keep `notesSearchQuery`, `notesServiceFilter`, `notesPayloadFilter`, `notesSeverityFilter`, and `notesTagFilter` strictly scoped to `filteredLogNotes` without touching live log projection.
- Preset tags (`Bug`, `Slow`, `Before`, `After`, `Auth`, `SQL`) plus inline custom tag entry on each note card, stored normalized (trimmed, case-insensitive deduplicated).

## Risks / Trade-offs

- **Large persisted notes file slowing launch or typing** -> Debounce writes on text edits (`300ms`), perform atomic JSON file I/O off the main thread for saves, and keep note analysis (`LogNotePreparedAnalysis`) completely asynchronous after load.
- **False positives in Unix epoch or stack-trace detection** -> Restrict epoch detection to plausible timestamps (`2001–2100`) paired with time-related JSON keys or explicit `key=value` log patterns, and filter stack-trace file links to paths that actually exist on disk.
- **Semantic JSON diff on very large nested payloads** -> Run `LogNoteDiffEngine` off `@MainActor` via `Task.detached`, cap recursive diff nodes safely if payloads are massive (with a truncation notice), and default the diff view to **Changes Only** so rendering stays crisp.
- **IDE CLI helper paths differing across macOS installations** -> Probe known bundle CLI paths before invoking `--goto` / `--line`, always falling back cleanly to `/usr/bin/open -a <appBundlePath> <filePath>` so clicking a stack-trace chip never fails silently.
- **Existing `RuntimeStore` tests inadvertently reading/writing real Application Support notes** -> Default `RuntimeStore.init` in production to `LogNotesStore.defaultFileStore()`, while allowing `notesStore: any LogNotesPersisting` injection (defaulting cleanly in tests or isolating via temporary directories) so tests remain hermetic and reproducible.
