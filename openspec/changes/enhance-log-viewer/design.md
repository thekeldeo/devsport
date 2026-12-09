# Design

## Context

See `proposal.md` for motivation and `specs/enhanced-log-viewer/spec.md` for observable requirements.

Today, DevBar's Desktop Console (`ProcessConsoleWindowView`) resolves `RuntimeStore.selectedConsoleItems` into a single `ConsoleTarget?` (`selectedConsoleTarget`), which drives `ProcessLogService` for one process or Docker container at a time (`5_000` entry cap, 75ms/200-entry batching). Selecting 2+ items sets `selectedConsoleTarget = nil` and renders `multiSelectionDetailView` without any log stream. `LogEntry` does not record which service produced it, `logRow(_:)` renders plain `Text(entry.message)`, and `ExternalToolService` already supports launching shell commands in Terminal, iTerm2, and Ghostty.

## Goals / Non-Goals

**Goals:**
- Evolve `ProcessLogService` and `RuntimeStore` to stream multiple targets concurrently into one chronological, service-tagged feed while keeping single-target behavior intact.
- Provide fast, zero-dependency Swift parsing and highlighting for search queries, embedded JSON, and embedded SQL without stalling scrolling on 5,000–10,000 entry buffers.
- Support granular row selection, targeted copy presets, and safe AI agent export/launch.

**Non-Goals:**
- Modifying the menu bar `LogDrawerView`.
- Background indexing of unselected macOS processes.
- Adding third-party Swift package dependencies.

## Decisions

### 1. Multi-Target `ProcessLogService` & `LogEntry` Metadata
- **Decision**: Extend `LogEntry` in `LogModelsAndUnifiedLog.swift` with optional `targetID: String?`, `serviceLabel: String?`, and `serviceColorIndex: Int?` (defaulting to `nil` so existing callers and tests remain source-compatible). Introduce `ProcessLogTargetDescriptor` (`target: ConsoleTarget`, `targetID: String`, `serviceLabel: String`, `colorIndex: Int`) and `ProcessLogService.selectTargets(_:supervisedProcesses:retainedEntries:)`. Keep `selectTarget(_:supervisedProcesses:)` as a thin wrapper calling `selectTargets`.
- **Buffer & Batching**: Use `10_000` max entries when `targets.count > 1` (and `5_000` for single-target), preserving the existing 75ms / 200-entry `enqueueEntries` batching and `sessionToken` cancellation guard.
- **Alternatives Considered**: Creating separate `ProcessLogService` actors per target and merging arrays on the main actor. Rejected because merging and sorting N snapshots on every 75ms UI tick causes extra main-actor allocations; merging inside the single `ProcessLogService` actor keeps sequence ordering atomic and snapshot delivery O(1) to the UI.

### 2. `RuntimeStore` Multi-Selection Sync & Mute State
- **Decision**: Keep `selectedConsoleTarget` for single-target metadata header and relaunch/terminate controls, and add `selectedLogTargets: [ProcessLogTargetDescriptor]` derived from `selectedConsoleItems` whenever 1+ items are selected (covering running saved processes, live host processes, containers, and retained supervised logs for stopped saved processes).
- **State Additions**:
  - `mutedLogTargetIDs: Set<String>` (reset or pruned when selection changes)
  - `logSearchMode: LogSearchMode` (`.filter` | `.find`)
  - `selectedLogEntryIDs: Set<UInt64>` and `lastSelectedLogEntryID: UInt64?` (for `Shift`-click range selection)
  - `expandedStructuredLogEntryIDs: Set<UInt64>`
  - `activeSearchMatchIndex: Int`
- **Filtering**: `filteredConsoleLogEntries` excludes entries whose `targetID` is in `mutedLogTargetIDs`, applies source and severity filters, and applies `logSearchQuery` only when `logSearchMode == .filter`.

### 3. Pure-Swift `LogStructuredContentParser`
- **Decision**: Implement `LogStructuredContentParser` in `DevBarCore/Logging/` with a two-stage pipeline:
  1. **Cheap O(n) pre-check**: Skip JSON scanning unless `{` or `[` appears; skip SQL scanning unless a case-insensitive SQL keyword (`SELECT`, `INSERT`, `UPDATE`, `DELETE`, `WITH`, `CREATE`, `ALTER`, `DROP`) appears.
  2. **Extraction & Formatting**:
     - **JSON**: Scan balanced `{...}` / `[...]` spans (respecting string escapes), validate with `JSONSerialization.jsonObject`, and format with `[.prettyPrinted, .sortedKeys]`.
     - **SQL**: Extract SQL statement spans and insert line breaks/indentation before major clauses (`SELECT`, `FROM`, `WHERE`, `AND`, `OR`, `INNER/LEFT/RIGHT/FULL JOIN`, `GROUP BY`, `ORDER BY`, `HAVING`, `LIMIT`, `OFFSET`, `INSERT INTO`, `VALUES`, `UPDATE`, `SET`, `DELETE FROM`, `RETURNING`, `WITH`).
- **Tokenization & Caching**: Return lightweight token spans (`key`, `string`, `number`, `booleanNull`, `keyword`, `punctuation`, `plain`) so the SwiftUI view can build a syntax-colored `AttributedString` (and overlay search highlights). Cache parsed results in the view/store keyed by `LogEntry.sequence` so scrolling never re-parses.

### 4. `LogSearchHighlighter`
- **Decision**: Add `LogSearchHighlighter` in `DevBarCore/Logging/` to compute case-insensitive match ranges in a string and produce `AttributedString` highlights (highlighting all matches and distinguishing the active match when navigating in Find mode). Provide a match-index helper across `filteredConsoleLogEntries` so `Prev`/`Next` buttons map cleanly to a target `LogEntry.sequence` for `ScrollViewReader.scrollTo`.

### 5. `AILogExportService` & Terminal CLI Handoff
- **Decision**: Create `AILogExportService` in `DevBarCore/Tools/`:
  - **Markdown Bundle**: Formats selected services (name, PID/container, command, `cwd`, listening ports), active filter summary, and log lines (selected rows if `selectedLogEntryIDs` is non-empty, otherwise up to the last 500 visible rows with an explicit truncation notice).
  - **Temp File**: Writes the bundle to `FileManager.default.temporaryDirectory.appendingPathComponent("devbar-ai-logs-\(UUID().uuidString).md")` with POSIX permissions `0600`.
  - **CLI Discovery**: Scans `PATH` plus standard macOS install locations (`/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin`, `~/.npm-global/bin`) for `claude`, `codex`, `gemini`, and `opencode`.
  - **Launch**: Builds a shell command (e.g., `claude "Analyze the logs in '<path>'"`) and invokes `ExternalToolService.openWorkspace(directoryPath:with:command:)` in the primary service's `workingDirectory` (falling back to home directory). If the user's preferred terminal does not support `command` injection in `ExternalToolService.buildLaunchSpec` (currently only Terminal, iTerm2, and Ghostty support it), copy the Markdown bundle to clipboard and surface a clear status message so the user can paste directly.

## Risks / Trade-offs

- **High-throughput multi-service log bursts** → Keep `ProcessLogService`'s 75ms / 200-entry batching and cap multi-target buffers at `10_000` entries; `LazyVStack` + sequence-keyed structured-content cache prevent layout stalls.
- **False-positive SQL detection on normal prose** (e.g., `"select an option from the menu"`) → Require structural SQL pairing (e.g., `SELECT ... FROM`, `INSERT INTO`, `UPDATE ... SET`, `DELETE FROM`, `WITH ... AS`, or `CREATE/ALTER/DROP TABLE|INDEX|VIEW`) before showing the `SQL` pill.
- **Sensitive data in temp files for AI CLI launch** → Create temp files with `0600` owner-only permissions in the user's `NSTemporaryDirectory()`.
- **Non-supported terminal emulators for CLI launch** → `ExternalToolService.buildLaunchSpec` supports command execution for Terminal, iTerm2, and Ghostty; other terminals fall back gracefully to clipboard copy with an informative banner.
