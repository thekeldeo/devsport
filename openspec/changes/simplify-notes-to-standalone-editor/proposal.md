# Proposal

## Why

Users report lag when editing Notes. The card workbench runs analysis on each message edit and keeps Logs mounted behind it, so we need to isolate rendering and measure both sources of work.

## What Changes

- Give Notes independent editable documents, native clipboard shortcuts, find, undo and autosave. Preserve saved notes and one-way Send to Notes.
- Highlight and fold JSON, SQL, Mongoose calls, ORM queries and error traces inline in mixed text.
- **BREAKING** Replace cards, format tabs, decoder panels, facets, comparison, baseline and timeline controls with a single editor per active document.
- Suspend hidden log drawing while preserving stream capture and reading position.

## Capabilities

### New Capabilities

- `console-notes-editor` covers independent document editing, persistence, mixed syntax and folding.

### Modified Capabilities

## Impact

ProcessConsoleWindowView, RuntimeStore, LogNotesStore and their tests change. Use native macOS frameworks. Existing Logs contracts remain intact. This plan supersedes conflicting UI requirements in the pending add-log-notes-tab and enhance-console-notes-workbench changes. Neither has a published Notes spec.
