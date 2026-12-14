# Tasks

## 1. Measure and isolate documents

- [x] 1.1 Record a release baseline for a 1 MiB mixed paste followed by 100 keystrokes with idle and streaming Logs. Document hardware, stream rate, paste-to-display time, p95 input-to-display latency and hidden layouts.
- [x] 1.2 Introduce an independent document controller and version 1 persistence adapter. Extend LogNotesStoreTests to round-trip captured and scratch entries with IDs, order and metadata intact.
- [x] 1.3 Serialize debounced saves and flush on quit. Test immediate exit, stale writes and failure retry with injected storage.

## 2. Replace the workbench

- [x] 2.1 Build the native editor host with document switching, creation, deletion, details and secondary export actions. Verify first paste, Unicode, find, undo, redo and per-document selection and scroll restoration.
- [x] 2.2 Route Send to Notes through an ordered plain-text snapshot. Update RuntimeStoreNotesWorkbenchTests to verify independence after clear and target changes.
- [x] 2.3 Gate hidden log layout and disconnect editor observation from live updates. Test pause, tab return, retained positions and ordered resume while streaming.
- [x] 2.4 Remove card views, format tabs, comparison, baseline, facets, timeline, decoder UI and obsolete analysis triggers. Replace obsolete tests and verify no retired actions remain in menus or shortcuts.

## 3. Highlight and fold

- [x] 3.1 Build bounded mixed-text recognition and fold ranges. Test JSON, SQL, Mongoose, Prisma, Sequelize, TypeORM, error frames, quoted delimiters, incomplete blocks and long lines.
- [x] 3.2 Schedule incremental analysis with cancellation and revision checks. Test rapid edits and document switches with delayed results and verify marked text and caret stability.
- [x] 3.3 Add line numbers and keyboard-accessible fold controls. Test nested folds, exact clipboard content, find reveal, boundary edits and undo for every supported family.
- [x] 3.4 Document shortcuts, supported examples and fallback behavior in README.md. Paste each example and verify the documented behavior.

## 4. Integration

- [x] 4.1 Run swift test and swift build -c release. Exercise upgrade, edit, quit, reopen and rollback on copied data and compare saved fields.
- [x] 4.2 Repeat 1.1 under matching conditions and publish paired measurements. Verify input precedes analysis completion, zero stream-triggered hidden layouts or editor redraws and improved streaming p95. Investigate and retest regressions.
