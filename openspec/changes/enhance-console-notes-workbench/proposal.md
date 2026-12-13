# Proposal

## Why

DevBar's Desktop Console **Notes** tab (`add-log-notes-tab`) lets developers pin log lines out of the live stream with formatted JSON and SQL, but it currently stops at an in-memory, read-only pinned log clipboard. Turning Notes into a full developer debugging workbench—with AI/Markdown handoff, structured diffing, deep payload decoders, multi-service timing/context bridges, and persistent scratchpad organization—eliminates constant copy-pasting into external diff tools, JWT/epoch decoders, SQL runners, and text editors during live debugging sessions.

## What Changes

- **AI Handoff & Markdown Bug-Report Export**: Add **Send Notes to AI...** (reusing `AILogExportService` to launch Claude Code, Codex, Gemini CLI, or OpenCode with a curated Notes bundle) and **Copy / Export as Markdown** containing service metadata, timestamps, annotations, and fenced `json`/`sql` blocks for issues and PRs.
- **Note Comparison & Semantic Diff**: Allow selecting any two notes to inspect a dedicated diff view with semantic JSON diffing (ignoring key-ordering noise and highlighting added, removed, and modified paths/values) and line-based diffing for SQL and plain-text payloads.
- **Deep Dev Inspection, Runnable SQL & Interactive JSON**:
  - Extract and bind SQL parameters (e.g., `$1`, `?`, named params alongside sibling `params`/`bindings`/`args` fields) to offer **Copy Runnable SQL**.
  - Surface inline decoded insights for detected **JWTs** (header, payload, expiry status), **Unix epoch timestamps** (local + UTC), **URL query parameters**, and **stack-trace file paths** (`path:line` / `path:line:col` clickable to open in the user's preferred IDE via `ExternalToolService`).
  - Upgrade Notes payload blocks with a **full-height expand toggle**, **collapsible JSON subtrees**, and **click-to-copy JSONPath (`$.a.b[0]`) and field values**.
- **Multi-Service Timing Deltas & Live-Log Bridges**:
  - Display elapsed time deltas (`+142ms`, `+1.8s`) between consecutive notes or relative to a user-pinned **baseline anchor** note.
  - Add **Send with Context (±5 lines)** in the live Logs context menu and toolbar to capture a target row together with its surrounding lines.
  - Add **Jump to Log** on log-captured note cards to switch back to the **Logs** tab, select, and scroll to the original row whenever it still exists in the live buffer.
- **Freeform Scratchpad, Organization & Local Persistence**:
  - Add **New Note** and **Paste as Note** actions in the Notes toolbar (and empty state) so developers can jot down hypotheses or paste arbitrary JSON/SQL payloads from `curl`, Postman, or browsers with automatic structured detection and formatting.
  - Persist notes locally to Application Support JSON storage across app restarts (with atomic debounced writes, schema versioning, and graceful corruption fallback).
  - Add collapsible note cards, lightweight user tags (preset + custom), and Notes toolbar filter chips by **Service**, **Payload Kind** (JSON / SQL / Plain / Scratchpad), **Severity**, and **Tag**.

## Capabilities

### New Capabilities
- `console-notes-ai-export`: Curated Markdown bug-report export and local AI CLI handoff directly from the Console Notes tab.
- `console-notes-diff`: Two-note comparison mode with semantic JSON diffing and line-level SQL/text diffing.
- `console-notes-deep-inspection`: SQL parameter interpolation, inline developer value decoders (JWT, Unix epoch, URL query params, stack-trace IDE links), interactive collapsible JSON inspection with JSONPath copy, and full-height code block expansion.
- `console-notes-timeline-and-context`: Inter-note and baseline-anchored timestamp deltas, surrounding-line context capture (`±5` lines), and jump-to-source navigation back to the live Logs stream.
- `console-notes-scratchpad-and-persistence`: Freeform and clipboard-pasted scratchpad notes with automatic structured formatting, local persistence across application restarts, collapsible cards, tagging, and facet filtering.

### Modified Capabilities
<!-- No existing specs in openspec/specs/ are modified by this change. This change builds atop the in-flight `add-log-notes-tab` implementation in the codebase without altering existing `openspec/specs/` contracts. -->

## Impact

- `Sources/DevBarCore/Models/ProcessConsoleModels.swift` (extended `LogNoteEntry` Codable model with `kind`, `tags`, `isCollapsed`, `contextLines`, `workingDirectory`; diff, decoder, and filter models)
- `Sources/DevBarCore/Logging/` (new/extended helpers for SQL parameter binding, developer value decoders, JSON tree/path model, and semantic JSON / line diff engine)
- `Sources/DevBarCore/Tools/AILogExportService.swift` (Notes Markdown formatter and AI launch entry point)
- `Sources/DevBarCore/Tools/ExternalToolService.swift` (file-at-line IDE opening support for stack-trace links)
- `Sources/DevBarCore/Persistence/` (new `LogNotesStore` JSON file persistence under Application Support)
- `Sources/DevBarCore/Store/RuntimeStore.swift` (persistence hydration/saving, scratchpad CRUD, facet filters, tag management, compare selection, baseline delta anchor, `±5` context capture, Jump to Log, Notes AI/Markdown export, IDE open-at-line)
- `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift`, `Sources/DevBarApp/Views/NativeLogCell.swift`, `Sources/DevBarApp/Views/PagedLogView.swift` (Notes workbench toolbar, filter chips, scratchpad editor, diff view, interactive JSON/decoder/SQL UI, collapsible cards, `Send with Context (±5)`, `Jump to Log`)
- `Tests/DevBarCoreTests/` (comprehensive unit and store integration tests for all five capabilities)
