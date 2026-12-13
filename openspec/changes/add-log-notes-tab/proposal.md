# Proposal

## Why

Formatting and inspecting large JSON and SQL payloads inline inside a rapidly scrolling live log stream can disrupt tailing and add layout/hosting overhead, and pinned entries are lost once the live log ring buffer rolls over. Offering a dedicated **Notes** tab in the Desktop Console lets users push selected log lines out of the live stream into a calm, dedicated inspector with rich JSON and SQL formatting.

## What Changes

- **Console Detail Notes Tab**: Add a **Notes** tab alongside **Logs** in the Desktop Console detail pane, showing a badge count of saved notes.
- **Send to Notes Action**: Add a "Send to Notes" action in the log row context menu and toolbar/shortcut for single or multi-selected log entries.
- **Formatted JSON & SQL Inspector**: Render pushed log entries in the Notes tab with automatic, syntax-highlighted JSON and SQL pretty-printing (reusing `LogStructuredContentParser`, including nested JSON string expansion and embedded SQL extraction), copy-formatted actions, optional user annotations, and deletion/clearing.
- **Decoupled Lifecycle & Lightweight Stream**: Decouple Notes entries from the live log ring buffer so saved snippets persist across live log rollovers and target switches, while keeping the live Logs stream lightweight.

## Capabilities

### New Capabilities
- `console-log-notes-tab`: Dedicated Desktop Console Notes tab for pinning selected log entries and inspecting pretty-printed, syntax-highlighted JSON and SQL payloads outside the live log stream.

### Modified Capabilities
<!-- No existing specs in openspec/specs/ are modified by this change. -->

## Impact

- `Sources/DevBarCore/Logging/` (reusing `LogStructuredContentParser.swift`)
- `Sources/DevBarCore/Models/ProcessConsoleModels.swift`
- `Sources/DevBarCore/Store/RuntimeStore.swift`
- `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift`
- `Sources/DevBarApp/Views/NativeLogCell.swift`
- `Tests/DevBarCoreTests/`
