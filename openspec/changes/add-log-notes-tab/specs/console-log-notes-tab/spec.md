# Spec Delta

## Purpose

Provides a dedicated Notes tab in the Desktop Console detail pane where users can pin selected log entries out of the live stream and inspect pretty-printed, syntax-highlighted JSON and SQL payloads with annotations, copy actions, and independent lifecycle management.

## ADDED Requirements

### Requirement: Console detail Logs and Notes tabs
The Desktop Console detail pane SHALL provide a tab switcher between **Logs** and **Notes**, displaying a badge count on the **Notes** tab whenever at least one note is saved.

#### Scenario: Updating the Notes badge count
- **WHEN** the user saves one or more log entries to Notes while viewing the Console
- **THEN** the **Notes** tab badge count updates immediately to reflect the total number of saved notes
- **AND** clearing or deleting notes updates or hides the badge count accordingly

#### Scenario: Switching between Logs and Notes preserves Console state
- **WHEN** the user switches from **Logs** to **Notes** and back to **Logs**
- **THEN** the active sidebar selection, live log stream, active filters, search query, and pause/tail state remain unchanged

#### Scenario: Viewing Notes without an active running target
- **WHEN** no process is selected in the sidebar or a stopped saved process is selected and the user selects the **Notes** tab
- **THEN** the **Notes** inspector remains accessible and displays all saved notes

#### Scenario: Deep-linking from the menu bar popover opens the Logs tab
- **WHEN** the **Notes** tab is currently active in the Console window and the user clicks a Logs action from the menu bar popover for a process or container
- **THEN** the Console activates the **Logs** tab and selects that target's log view

### Requirement: Sending log entries to Notes
The system SHALL provide a **Send to Notes** action in the log row context menu, the log filter toolbar, and a keyboard shortcut (`Cmd+Shift+N`) for single or multi-selected log entries.

#### Scenario: Sending a single log row from its context menu
- **WHEN** the user right-clicks an unselected log row (or the sole selected row) and chooses **Send to Notes**
- **THEN** that log entry is captured in **Notes** and the Console remains on the **Logs** tab

#### Scenario: Sending multi-selected log rows via toolbar or shortcut
- **WHEN** the user selects multiple log rows and clicks the toolbar **Send to Notes** action or presses `Cmd+Shift+N`
- **THEN** all selected rows are captured in **Notes** in chronological order

#### Scenario: Context menu on a row within a multi-row selection
- **WHEN** multiple log rows are selected, the user right-clicks one of the selected rows, and chooses **Send to Notes**
- **THEN** all selected rows are captured in **Notes** in chronological order

#### Scenario: Preventing duplicate notes for the same live log entry
- **WHEN** the user triggers **Send to Notes** on a log entry that is already saved in **Notes** from the same live log session
- **THEN** the system does not create a duplicate note for that entry
- **AND** if that note is later deleted, sending the same live log entry again creates a new note

### Requirement: Decoupled Notes lifecycle and lightweight live stream
Each saved note SHALL capture an immutable snapshot of the log entry's full message and metadata so notes persist independently of the live log ring buffer, target switches, and live row rendering.

#### Scenario: Surviving live log ring buffer rollovers and Clear Logs
- **WHEN** the live log buffer rolls over past a pinned entry or the user clicks **Clear** in the **Logs** toolbar
- **THEN** previously saved notes remain intact in the **Notes** tab with their full message text and metadata

#### Scenario: Persisting across sidebar target switches and process exit
- **WHEN** the user sends log entries from one target to **Notes** and then switches to another process or container (or the original process exits)
- **THEN** the saved notes remain available in the **Notes** tab labeled with their original service and source metadata

#### Scenario: Keeping the live Logs stream lightweight
- **WHEN** the user sends a collapsed log row (including a long multi-kilobyte JSON payload) to **Notes**
- **THEN** the live **Logs** row remains collapsed without forcing inline expansion or interrupting live tailing

### Requirement: Automatic formatted JSON and SQL inspection in Notes
The **Notes** tab SHALL automatically detect, pretty-print, and syntax-highlight JSON and SQL payloads inside saved notes, including nested JSON string expansion and embedded SQL extraction.

#### Scenario: Inspecting a JSON note with nested JSON strings
- **WHEN** a saved note contains a JSON object or array whose string fields contain nested JSON payloads
- **THEN** the note card automatically renders the syntax-highlighted, pretty-printed JSON payload expanded by default
- **AND** provides a toggle to switch between raw JSON string values and recursively expanded nested JSON formatting

#### Scenario: Extracting embedded SQL inside a JSON note
- **WHEN** a saved note contains a JSON payload with one or more string fields containing SQL queries
- **THEN** the note card renders the formatted JSON payload and automatically displays each extracted SQL query in a dedicated syntax-highlighted, pretty-printed SQL section labeled with its JSON key path

#### Scenario: Inspecting a standalone or embedded SQL note
- **WHEN** a saved note contains a SQL statement outside JSON
- **THEN** the note card automatically renders the syntax-highlighted, pretty-printed SQL statement with clause line breaks alongside the original log message context

#### Scenario: Inspecting a plain-text note
- **WHEN** a saved note does not contain valid JSON or SQL
- **THEN** the note card renders the full untruncated monospaced log message cleanly with text selection enabled

### Requirement: Note copy, annotation, search, and management actions
The **Notes** tab SHALL allow users to copy formatted, raw, or full-line note contents, add optional annotations per note, filter notes by search text, and delete individual notes or clear all notes.

#### Scenario: Copying formatted, raw, or full-line content from a note
- **WHEN** the user chooses Copy Formatted, Copy Raw, Copy Formatted SQL (when present), or Copy Full Line on a note card
- **THEN** the corresponding formatted payload, raw extracted payload, or formatted log line is copied to the system clipboard

#### Scenario: Adding and editing an optional user annotation
- **WHEN** the user enters or edits text in a note's annotation field
- **THEN** the annotation is stored with that note and persists across tab and sidebar target switches without affecting the live **Logs** stream

#### Scenario: Searching within saved notes
- **WHEN** the user enters a search query in the **Notes** tab search field
- **THEN** only notes matching the query in their message, formatted structured payloads, service label, source, or annotation text are displayed with matching substrings highlighted

#### Scenario: Deleting a single note or clearing all notes
- **WHEN** the user deletes an individual note or activates **Clear Notes**
- **THEN** the targeted note or all notes are removed from the **Notes** tab and the badge count updates without clearing or modifying the live **Logs** stream
