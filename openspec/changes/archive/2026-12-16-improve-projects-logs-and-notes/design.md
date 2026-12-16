# Design

## Context

See `proposal.md` for motivation and scope. The current codebase spans `DevBarCore` (models, codecs, process supervisor, `RuntimeStore`, AI export) and `DevBarApp` (SwiftUI/AppKit views for the menu bar popover, Saved Project editor, virtualized `PagedLogView`/`NativeLogCell`, and `NotesView`).

Key existing constraints:
- `SavedProjectProcess` is persisted via `Codable` in `PreferencesStore` (`preferences.json`); new fields must decode cleanly with defaults for existing user files.
- `ProcessSupervisor` already implements `stopAll(gracePeriod:)` and tracks active supervised processes, while `AppDelegate` currently only calls `store.stop()` in `applicationWillTerminate` without intercepting `applicationShouldTerminate`.
- `PagedLogView` virtualizes up to 100k+ log rows by recycling `NativeLogCell` views; any text selection mechanism must preserve virtualization and avoid replacing `PagedLogView` with a non-virtualized `NSTextView`.
- `NoteEditor` (`NotesView.swift`) initializes `NoteTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))` before `NoteScrollView` has a non-zero frame, and attaches a 64pt vertical `NoteRuler`; `EditorHost` resizes `editor.scroll.frame` without syncing `text.frame.width` or `text.textContainer?.containerSize.width` to `scroll.contentSize.width`.

## Goals / Non-Goals

**Goals:**
- Provide fast, zero-dependency `package.json` script discovery and Porthole JSON project serialization while remaining backward-compatible with legacy `mprocs.yaml` imports and existing persisted preferences.
- Keep `PagedLogView` virtualized and fast while enabling smooth click-and-drag text selection across multiple log rows.
- Fix the `NotesView` width bug at the `NoteScrollView` layout layer so it works reliably across all window sizes and tab switches.
- Keep Copy UX minimal and predictable, and make Notes → AI handoff immediately actionable with timestamps, service labels, and AI prompt framing.

**Non-Goals:**
- Replacing `PagedLogView` with a single monolithic `NSTextView` (would regress memory and streaming performance on large logs).
- Supporting workspace monorepo recursive scanning for `package.json` beyond the selected `package.json` file (users can still import multiple `package.json` files or add processes manually).
- Changing the on-disk `LogNotesStore` v1 envelope format.

## Decisions

### 1. Saved Project JSON Codec & `package.json` Importer (`DevBarCore/Persistence`)
- **Porthole JSON schema (`SavedProjectJSONCodec`)**:
  - Structure:
    ```json
    {
      "version": 1,
      "name": "My SaaS",
      "processes": [
        {
          "name": "web",
          "command": "npm run dev",
          "workingDirectory": "/path/to/web",
          "port": 3000,
          "startByDefault": true
        }
      ]
    }
    ```
  - Export writes pretty-printed, sorted-keys JSON (`.json`) via `JSONEncoder`.
  - Import auto-detects file type by extension (`.json` vs `.yaml`/`.yml`) or content fallback: `.json` uses `SavedProjectJSONCodec` (resolving relative `workingDirectory` against the JSON file's parent folder), while `.yaml`/`.yml` delegates to `MprocsConfigCodec`.
  - *Alternative considered*: Removing `MprocsConfigCodec` entirely. Keeping it as an import fallback avoids breaking existing users' `mprocs.yaml` files while shifting the default UI and export to JSON.
- **`package.json` importer (`PackageJSONImporter`)**:
  - Parses top-level `name` (fallback to parent directory name), `packageManager` field, and `scripts` dictionary.
  - Detects package manager runner in order: `packageManager` field prefix (`pnpm`, `yarn`, `bun`, `npm`), then lockfile in the same directory (`pnpm-lock.yaml` → `pnpm run`, `yarn.lock` → `yarn`, `bun.lock`/`bun.lockb` → `bun run`), defaulting to `npm run`.
  - Auto-enables scripts matching common run/dev patterns: exact matches (`dev`, `start`, `serve`, `watch`, `preview`, `develop`, `server`, `local`) or prefix/suffix matches (`dev:*`, `start:*`, `*:dev`, `*:start`). All other scripts (e.g. `build`, `test`, `lint`) are included in the preview list as disabled by default so the user can opt in or opt out.
  - Presents a lightweight SwiftUI sheet (`PackageJSONImportSheet`) showing project name and a toggleable checklist of discovered scripts before calling `store.createSavedProject(...)`.

### 2. Per-Service `startByDefault`
- Add `public var startByDefault: Bool` (default `true`) to `SavedProjectProcess` and `SavedProjectProcessDraft`.
- Implement custom `init(from decoder:)` on `SavedProjectProcess` using `decodeIfPresent(Bool.self, forKey: .startByDefault) ?? true` so existing persisted `preferences.json` files decode without migration errors.
- In `RuntimeStore.startProject(id:)`, filter `project.processes` to `process.startByDefault` when building `candidateProcesses`. Individual `startSavedProcess(_:)` ignores `startByDefault` so users can always start disabled services manually.
- In `SavedProjectEditorView`, add a `"Start by default"` toggle in `processFields(process:)`. In `MenuBarPopoverView` / `ProcessConsoleWindowView`, enable "Start All" when at least one `startByDefault` process is not running (or show a subtle visual cue for manual-only services).

### 3. Quit Confirmation & Clean Supervised Process Shutdown
- Implement `applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply` on `AppDelegate`.
- Query `store.runningSupervisedProcessNames()` (synchronously derived from `store.supervisedProcesses.filter { $0.state == .running || $0.state == .starting }`).
- If empty, call `store.stop()` and return `.terminateNow`.
- If non-empty:
  - Present a native `NSAlert` (`NSApp.activate(ignoringOtherApps: true)` first so it is visible even when quitting from the menu bar popover) explaining: *"Quitting Porthole will also stop N running process(es) started by Porthole."* (listing up to 5 process names/commands).
  - Buttons: `"Quit & Stop Processes"` (default/destructive) and `"Cancel"`.
  - If cancelled, return `.terminateCancel`.
  - If confirmed, return `.terminateLater`, launch a `Task { @MainActor in await store.stopAndTerminateSupervisedProcesses(); NSApp.reply(toApplicationShouldTerminate: true) }` that calls `await supervisor.stopAll(gracePeriod: 1.5)` and `store.stop()`.
- *Alternative considered*: Stopping synchronously in `applicationWillTerminate`. Using `applicationShouldTerminate` + `.terminateLater` lets the user cancel and gives `ProcessSupervisor.stopAll` time to send `SIGTERM` cleanly before exiting.

### 4. Cross-Line Drag Text Selection in `PagedLogView`
- **Model**: Add a lightweight `LogTextSelection` value type representing `(anchor: LogTextPoint, head: LogTextPoint)` where `LogTextPoint` is `(sequence: UInt64, charOffset: Int)` in a row's selectable display text (`entry.message`, or full rendered line text — using `entry.message` plus optional line-level full-row selection when dragging across rows).
- **Interaction**:
  - `PagedLogView` coordinates drag selection across visible `NativeLogCell` instances:
    - On `mouseDown` inside a `NativeLogCell`'s text area without `Cmd`/`Shift` modifiers, record the anchor `(sequence, charOffset)` computed from the cell's text layout.
    - On `mouseDragged` (beyond a small drag threshold, e.g. 3pt), track the pointer in `canvas` coordinates, hit-test the target `NativeLogCell` (or clamp to top/bottom visible row and auto-scroll gently if dragged past the viewport edge), compute the head `(sequence, charOffset)`, and update `textSelection`.
    - Render the selected character range highlight inside each visible `NativeLogCell` (via background rect drawing or attributed string highlight in `NativeLogCell` without relying on a single-row `NSTextField` field editor).
    - On `mouseUp` with no drag movement, clear `textSelection` and fall back to normal single-row selection (`selectLogEntry`).
  - **Extraction**: `PagedLogView.selectedText()` iterates `rows` between `min(anchor, head)` and `max(anchor, head)` in chronological order, slicing the start/end row by `charOffset` and taking full lines in between, joined by `"\n"`.
  - **Keyboard & Menu**: `Cmd+C` in `PagedLogView` checks `selectedText()` first; if non-empty, copies it directly. Otherwise falls back to copying `selectedLogEntryIDs`.
- *Alternative considered*: Switching `MessageField` to a single shared `NSTextView`. Rejected because a single `NSTextView` cannot virtualize 100k+ streaming rows without severe layout cost.

### 5. Simplified Log Copy UX
- **Row Context Menu (`NativeLogCell.addLogActions`)**:
  - Replace `Copy Message`, `Copy Full Line`, `Copy Selected`, and 4 separate structured copy entries with:
    - Primary `Copy` (copies active drag text selection if present; else selected rows if any; else the clicked row's full line).
    - If structured payload is detected (`info != nil`): a single `Copy Formatted <JSON/SQL>` item.
    - Separator
    - `Send to Notes` (or `Send N Selected to Notes`)
    - `Send with Context (±5 lines)`
    - `Send to AI...` submenu (`Copy for AI`, plus detected AI CLIs)
- **Toolbar (`ConsoleFilterToolbarView`)**:
  - Replace the 5-item `Copy` dropdown (`Copy Selected`, `Copy Visible`, `Copy Last 100 Lines`, `Copy Errors Only`, `Copy Raw Messages`) with a primary `Copy` button (copies active text selection → else selected rows → else visible logs) plus a compact secondary menu or streamlined 3-item menu (`Copy Selected` / `Copy Visible` / `Copy Errors Only`) so the common case is one click.

### 6. Full-Width Notes Editor (`NotesView.swift`)
- Root cause: `NoteTextView` is initialized at width `600` while `NoteScrollView` is `.zero`; `NoteScrollView` never explicitly resizes `documentView` width to `contentSize.width` during `layout()` or `viewDidMoveToWindow()`.
- Fix in `NoteScrollView`:
  - Override `layout()` and also call a `syncDocumentWidth()` helper in `viewDidMoveToWindow()` and `EditorHost.updateNSView`:
    ```swift
    func syncDocumentWidth() {
        guard let text = documentView as? NSTextView else { return }
        let targetWidth = max(120, contentSize.width)
        if abs(text.frame.width - targetWidth) > 0.5 {
            text.setFrameSize(NSSize(width: targetWidth, height: max(text.frame.height, contentSize.height)))
        }
        if let container = text.textContainer {
            let desired = NSSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
            if abs(container.containerSize.width - desired.width) > 0.5 {
                container.containerSize = desired
            }
        }
    }
    ```
  - Ensure `text.minSize = NSSize(width: 0, height: 0)`, `text.isHorizontallyResizable = false`, `text.textContainer?.widthTracksTextView = true`.

### 7. Timestamp & Service Label in Notes + AI Instruction Framing
- **Log-to-Notes formatting (`RuntimeStore`)**:
  - Add a shared formatter helper `formatLogEntryForNotes(_ entry: LogEntry) -> String`:
    - Formats as `[\(entry.formattedTimestamp)] [\(label)] \(entry.message)` when `entry.serviceLabel` is non-empty (or falls back to the active single-target display label when `entry.serviceLabel` is nil), and `[\(entry.formattedTimestamp)] \(entry.message)` if no label is available.
  - Use this helper in both `sendLogEntriesToNotes` and `sendLogEntryWithContextToNotes`.
- **Notes AI Export (`AILogExportService.formatNotesMarkdownBundle`)**:
  - Add an `## Instructions` section near the top of the Markdown bundle instructing the AI assistant to analyze the captured logs/notes (referencing timestamps and service labels to correlate events across services, identify root causes, and propose fixes).
  - Also surface a direct `Copy for AI` button in the Notes toolbar (or keep `Copy as Markdown` / `Export to AI…` clearly labeled) so users can copy the AI-ready bundle in one click from Notes.

## Risks / Trade-offs

- **Cross-line drag selection vs. single-row click/double-click** → Use a 3pt drag threshold so plain clicks still select rows and Shift/Cmd-clicks still extend row selection. Double-clicking a word can select that word within the row.
- **Process termination timeout on Quit** → Cap `supervisor.stopAll(gracePeriod: 1.5)` so quitting never hangs indefinitely if a child process ignores `SIGTERM` (existing `ProcessSupervisor` escalates to `SIGKILL` after grace period).
- **Backward compatibility of `mprocs.yaml`** → Keeping `MprocsConfigCodec` for `.yaml`/`.yml` imports ensures existing workflows continue working while all new exports use JSON.
