# Tasks

## 1. Saved Projects: `startByDefault`, JSON Codec, and `package.json` Importer

- [x] 1.1 Add `startByDefault: Bool = true` to `SavedProjectProcess` and `SavedProjectProcessDraft` (with backward-compatible `Codable` decoding when the key is absent), update `RuntimeStore.startProject(id:)` to skip processes where `startByDefault == false`, and add unit tests in `Tests/DevBarCoreTests/RuntimeStoreSavedProjectsTests.swift` verifying decoding defaults, `Start All` skipping disabled services, and individual `startSavedProcess` still launching them.
- [x] 1.2 Implement `SavedProjectJSONCodec` in `Sources/DevBarCore/Persistence/` to encode/decode Porthole JSON project files (`name`, `processes` with `name`, `command`, `workingDirectory`, `port`, `startByDefault`, resolving relative paths on import), add `RuntimeStore` JSON import/export methods (auto-detecting JSON vs legacy `mprocs.yaml` on import), and add unit tests verifying JSON round-trip, relative path resolution, and legacy `mprocs.yaml` import compatibility.
- [x] 1.3 Implement `PackageJSONImporter` in `Sources/DevBarCore/Persistence/` to parse `package.json` `scripts`, detect the package manager (`packageManager` field or lockfile, defaulting to `npm run`), and auto-enable common run scripts (`dev`, `start`, `serve`, `watch`, `preview`, `develop`, `dev:*`, `start:*`, `*:dev`, `*:start`) while leaving utility scripts disabled by default; add unit tests covering script detection, package manager detection, and default selection flags.
- [x] 1.4 Update `SavedProjectEditorView.swift`, `MenuBarPopoverView.swift`, and `ProcessConsoleWindowView.swift` to add the `Start by default` toggle per service, switch project export to `.json` and project import to accept `.json`/`.yaml`/`.yml`, and add a `PackageJSONImportSheet` allowing users to enable/disable discovered `package.json` scripts before creating a saved project; verify the app builds cleanly with `swift build`.

## 2. Quit Confirmation and Clean Supervised Process Shutdown

- [x] 2.1 Add `RuntimeStore.runningSupervisedProcesses()` and `RuntimeStore.stopAndTerminateSupervisedProcesses()` (calling `supervisor.stopAll(gracePeriod: 1.5)` and `stop()`), implement `AppDelegate.applicationShouldTerminate(_:)` in `Sources/DevBarApp/DevBarApp.swift` to show a native confirmation alert when Porthole-managed processes are running (and terminate immediately when none are running), and add a unit test verifying `runningSupervisedProcesses()` and `stopAndTerminateSupervisedProcesses()` stop active supervised processes.

## 3. Log Viewport: Cross-Line Drag Text Selection and Simplified Copy UX

- [x] 3.1 Add a `LogTextSelection` model and cross-line click-and-drag text selection handling in `PagedLogView.swift` and `NativeLogCell.swift` (3pt drag threshold preserving single-row click and `Cmd`/`Shift` row selection, character-range highlight rendering across visible cells, `selectedText()` extraction across rows joined by newlines, and `Cmd+C` prioritizing dragged text over row selection); add unit tests for `LogTextSelection` range normalization and multi-line text extraction.
- [x] 3.2 Simplify Copy actions in `NativeLogCell.swift` (single primary `Copy` action + at most one structured-payload `Copy Formatted <JSON/SQL>` item, removing redundant `Copy Message` / `Copy Full Line` / `Copy Selected` clutter) and `ConsoleFilterToolbarView` in `ProcessConsoleWindowView.swift` (context-aware primary `Copy` button with streamlined secondary presets); verify compilation and existing console tests pass.

## 4. Notes Editor: Full-Width Layout and Timestamp/Label AI Export

- [x] 4.1 Fix `NoteScrollView` and `NoteEditor` in `Sources/DevBarApp/Views/NotesView.swift` to synchronize `NoteTextView.frame.width` and `textContainer.containerSize.width` with `scroll.contentSize.width` on layout, `viewDidMoveToWindow`, and `EditorHost.updateNSView` so sent logs wrap to the full available pane width; verify with `swift build` and `swift test --filter RuntimeStoreNotesWorkbenchTests`.
- [x] 4.2 Update `RuntimeStore.sendLogEntriesToNotes` and `sendLogEntryWithContextToNotes` to format each transferred entry with its timestamp and service label (e.g., `[HH:mm:ss.SSS] [service] message`), update `AILogExportService.formatNotesMarkdownBundle` to include an `## Instructions` section for AI analysis, expose a direct `Copy for AI` action in `NotesView.swift`, and add unit tests in `Tests/DevBarCoreTests/RuntimeStoreNotesWorkbenchTests.swift` and `Tests/DevBarCoreTests/AILogExportServiceTests.swift` verifying timestamps, labels, and AI instruction output.

## 5. Final Verification

- [x] 5.1 Run the full test suite (`swift test`) and release/debug app build (`swift build`) to confirm all unit and integration tests pass with zero regressions.
