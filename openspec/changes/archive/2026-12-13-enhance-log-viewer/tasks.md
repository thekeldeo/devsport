# Tasks

## 1. Multi-Target Log Models and Streaming Service

- [x] 1.1 Extend `LogEntry` in `Sources/DevBarCore/Logging/LogModelsAndUnifiedLog.swift` with optional `targetID: String?`, `serviceLabel: String?`, and `serviceColorIndex: Int?` (defaulting to `nil`), and add `ProcessLogTargetDescriptor` and `LogSearchMode` types; verify `swift build` succeeds with all existing callers intact.
- [x] 1.2 Add `selectTargets(_:supervisedProcesses:retainedEntries:)` to `Sources/DevBarCore/Logging/ProcessLogService.swift` (and delegate `selectTarget(_:supervisedProcesses:)` to it), supporting concurrent streaming across multiple host processes and Docker containers with `10_000` max entries in multi-target mode and per-target supervised log tracking; verify via unit tests in `Tests/DevBarCoreTests/ProcessLogServiceTests.swift` covering interleaved multi-target output, retained entries, and clean cancellation when targets change.

## 2. Structured Content Parser and Search Highlighter

- [x] 2.1 Implement `LogStructuredContentParser` in `Sources/DevBarCore/Logging/LogStructuredContentParser.swift` to detect, pretty-print, and tokenize both full-line and embedded JSON objects/arrays and SQL statements (`SELECT`, `INSERT`, `UPDATE`, `DELETE`, `WITH`, `CREATE`, `ALTER`, `DROP`) with structural guards against prose false positives; verify with unit tests in `Tests/DevBarCoreTests/LogStructuredContentParserTests.swift`.
- [x] 2.2 Implement `LogSearchHighlighter` in `Sources/DevBarCore/Logging/LogSearchHighlighter.swift` to compute case-insensitive match ranges, build highlighted `AttributedString` values (distinguishing active match from other matches), and index matches across `[LogEntry]` for `Prev`/`Next` navigation; verify with unit tests in `Tests/DevBarCoreTests/LogSearchHighlighterTests.swift`.

## 3. AI Agent Log Export and CLI Launch Service

- [x] 3.1 Implement `AILogExportService` in `Sources/DevBarCore/Tools/AILogExportService.swift` to format Markdown context bundles (selected services metadata, active filters, selected or capped 500 recent visible log lines), write `0600` temp files, discover installed AI CLIs (`claude`, `codex`, `gemini`, `opencode`), and build terminal launch commands via `ExternalToolService`; verify with unit tests in `Tests/DevBarCoreTests/AILogExportServiceTests.swift`.

## 4. RuntimeStore Multi-Target Session, Selection, and Copy State

- [x] 4.1 Update `Sources/DevBarCore/Store/RuntimeStore.swift` to resolve `selectedLogTargets` from `selectedConsoleItems` (including retained supervised logs for stopped saved processes), drive `ProcessLogService.selectTargets`, and manage `mutedLogTargetIDs`, `logSearchMode`, `selectedLogEntryIDs`, `expandedStructuredLogEntryIDs`, and `activeSearchMatchIndex`; verify with unit tests in `Tests/DevBarCoreTests/RuntimeStoreConsoleTests.swift`.
- [x] 4.2 Add granular copy formatting methods (`Copy Selected`, `Copy Visible`, `Copy Last 100 Lines`, `Copy Errors Only`, `Copy Raw Messages`) and AI handoff actions (`copyLogsForAI`, `launchAIAgent`) to `RuntimeStore`; verify clipboard formatting and mute/Find-mode filtering with unit tests in `Tests/DevBarCoreTests/RuntimeStoreConsoleTests.swift`.

## 5. Desktop Console Log Viewer UI

- [x] 5.1 Update `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift` so selecting 2+ items renders a compact bulk-action header with clickable per-service mute/unmute chips above the shared filter toolbar and interleaved `logStreamViewer` with color-coded `[service]` badges; verify visually and via `swift build`.
- [x] 5.2 Update `filterToolbar` and `logRow(_:)` in `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift` to support `Filter` / `Find` mode toggle, match count + `Prev`/`Next` scroll navigation, highlighted search matches, clickable `{JSON}` / `SQL` pills with inline max-height syntax-colored expansion (`Copy Formatted` / `Copy Raw`), multi-row selection (`Click`/`Cmd`-click/`Shift`-click + `Cmd+C`), toolbar `Copy` menu, per-row context menu, and `AI` handoff menu; verify `swift build` succeeds without warnings or errors.

## 6. End-to-End Build and Test Verification

- [x] 6.1 Run `swift build` and `swift test` across the full package and verify all existing and newly added tests pass with zero failures.
