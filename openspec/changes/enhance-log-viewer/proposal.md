# Proposal

## Why

DevBar's Desktop Console (`ProcessConsoleWindowView` + `ProcessLogService`) currently streams logs for only a single selected process or container at a time, hides logs completely when 2+ services are selected, renders plain unhighlighted text, cannot format embedded JSON or SQL payloads, only supports copying all visible logs at once, and provides no workflow to hand logs off to AI coding agents. Enhancing the log viewer turns the Desktop Console into a practical multi-service debugging workspace without leaving DevBar.

## What Changes

- **Multi-Select Merged Log Streaming**: Selecting 2+ services (or clicking a Saved Project or folder group header) in the Console sidebar retains a compact bulk-action header with clickable per-service mute/unmute chips and streams an interleaved live log feed below with color-coded `[service]` badges.
- **Search Highlighting & Find/Filter Modes**: Highlight all matched substrings across log lines and expanded JSON/SQL blocks; toggle between **Filter** (hide non-matching rows) and **Find** (keep all rows visible for surrounding context) with match counts and `Prev` / `Next` jump navigation.
- **Inline JSON & SQL Parser**: Pure-Swift detection and formatting of full-line and embedded JSON objects/arrays and SQL statements (`SELECT`, `INSERT`, `UPDATE`, `DELETE`, `WITH`, `CREATE`, `ALTER`, `DROP`), exposed via clickable `{JSON}` / `SQL` pills that expand a syntax-colored, max-height scrollable block directly underneath the log row.
- **Granular Copy & Multi-Row Selection**: Click / `Cmd`-click / `Shift`-click row selection + `Cmd+C`, toolbar **Copy** menu (`Copy Selected`, `Copy Visible`, `Copy Last 100 Lines`, `Copy Errors Only`, `Copy Raw Messages`), and per-row context menu (`Copy Message`, `Copy Full Line`, `Copy Formatted JSON/SQL`, `Send to AI...`).
- **AI Agent Handoff**: `Copy for AI` (structured Markdown context bundle with service metadata, active filters, and logs) plus direct CLI launch (`claude`, `codex`, `gemini`, `opencode`) in the user's preferred terminal inside the service's working directory using a temp Markdown file.

## Capabilities

### New Capabilities
- `enhanced-log-viewer`: Multi-service merged log streaming, search highlighting with Find/Filter modes, inline JSON/SQL parsing and formatting, granular log selection/copying, and AI agent log export/launch in the Desktop Console.

### Modified Capabilities
<!-- No existing specs in openspec/specs/ are modified by this change. -->

## Impact

- `Sources/DevBarCore/Logging/`: `LogModelsAndUnifiedLog.swift`, `ProcessLogService.swift`, new `LogStructuredContentParser.swift`, new `LogSearchHighlighter.swift`
- `Sources/DevBarCore/Tools/`: `ExternalToolService.swift`, new `AILogExportService.swift`
- `Sources/DevBarCore/Store/RuntimeStore.swift`
- `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift`
- `Tests/DevBarCoreTests/`: unit tests for multi-target streaming, JSON/SQL parsing, search highlighting, copy formatting, and AI export/CLI discovery

## Out of Scope

- Menu bar `LogDrawerView` remains lightweight (no multi-service streaming or inline JSON/SQL inspector).
- No global background log indexing of unselected macOS processes.
- No third-party Swift package dependencies.
