# Proposal

## Why

Several everyday workflows in Porthole have friction: setting up saved projects requires manual entry or YAML rather than importing `package.json` or JSON, every service in a project starts unconditionally on "Start All", and quitting the app gives no warning about stopping Porthole-launched processes. In the Console, logs can only be text-selected one line at a time, copy menus expose too many overlapping options, and logs sent to Notes wrap narrowly and lose their timestamp and service label needed for AI prompts.

## What Changes

- **Saved Projects (`package.json` import, JSON format, `startByDefault`, quit notice)**:
  - Add `package.json` import that reads `scripts`, detects the package manager (defaulting to `npm run <script>`), auto-enables common run/dev scripts (`dev`, `start`, `serve`, `watch`, `preview`, `develop`) by default, and presents a selectable list so users can disable scripts before importing.
  - Switch Saved Project export to a Porthole JSON format (preserving `name`, `command`, `workingDirectory`, `port`, and `startByDefault`) and allow importing both Porthole JSON and legacy `mprocs.yaml` files.
  - Add a per-process `startByDefault` boolean (default `true`, backward-compatible with existing stored projects) editable in the Saved Project editor; `Start All` skips processes where `startByDefault` is `false` while individual Start remains available.
  - Intercept app termination (`applicationShouldTerminate`) when Porthole has running supervised processes: show a confirmation dialog notifying the user that quitting will stop all Porthole-managed processes, and stop them cleanly before exiting when confirmed.
- **Log Viewer (multi-line text selection and simplified Copy UX)**:
  - Add click-and-drag text selection across multiple log lines in the virtualized log viewport (`PagedLogView`) so users can drag-select arbitrary spans across rows and copy them directly.
  - Simplify the log toolbar and row context menu Copy actions: provide a primary context-aware **Copy** action (copies active text selection, else selected rows, else clicked row / visible logs) and remove redundant overlapping copy entries while keeping quick access to `Send to Notes` and `Send to AI...`.
- **Notes Editor (full-width layout and timestamp/label metadata for AI export)**:
  - Fix `NoteEditor` / `NoteScrollView` sizing so `NoteTextView` and its `NSTextContainer` always match the full available width of the Notes pane across initial mount, tab switches, and window resizes.
  - Include each log entry's timestamp and service label when sending logs to Notes (`Send to Notes` and `Send with Context`), and ensure Notes AI export / Copy for AI formats those lines with clear AI debugging instruction framing.

## Capabilities

### New Capabilities

_(None — all changes refine existing capabilities.)_

### Modified Capabilities

- `saved-projects`: Add `package.json` script import with selectable defaults, Porthole JSON export/import alongside legacy `mprocs.yaml` import, per-service `startByDefault` control, and quit confirmation that stops Porthole-managed processes.
- `enhanced-log-viewer`: Add cross-line drag text selection in the log viewport and simplify the Copy toolbar and context menu actions.
- `console-notes-editor`: Ensure full-width text layout in the Notes editor and preserve timestamp and service label metadata when transferring logs to Notes for AI handoff.

## Impact

- **Core models & persistence (`DevBarCore`)**: `SavedProjectProcess` (`startByDefault`), new `SavedProjectJSONCodec` & `PackageJSONImporter`, `RuntimeStore` (`startProject`, `sendLogEntriesToNotes`, `sendLogEntryWithContextToNotes`, `stopAllSupervisedProcesses`), `AILogExportService` (`formatNotesMarkdownBundle`).
- **App UI (`DevBarApp`)**: `DevBarApp.swift` (`AppDelegate.applicationShouldTerminate`), `SavedProjectEditorView.swift`, new `PackageJSONImportSheet.swift`, `ProcessConsoleWindowView.swift` (import/export actions, simplified toolbar), `PagedLogView.swift` & `NativeLogCell.swift` (cross-line text selection, simplified context menu), `NotesView.swift` (full-width container sync).
- **Tests (`DevBarCoreTests`)**: Unit tests for `PackageJSONImporter`, `SavedProjectJSONCodec`, `startByDefault` behavior in `RuntimeStore.startProject`, timestamp/label preservation in `sendLogEntriesToNotes`, and updated AI notes export formatting.
