# console-notes-editor Specification

## Purpose

Let developers edit mixed diagnostic text in local documents independently of live console output.

## Requirements

### Requirement: Plain text documents
Notes SHALL support multiple editable documents with native cut, copy, paste, select all, undo, redo and find.

#### Scenario: First paste
- **WHEN** a user opens empty Notes and pastes multiline Unicode text
- **THEN** the editor accepts it immediately with whitespace intact and no format tabs, cards, decoder panels, facets, timeline, Compare or Set Baseline controls

#### Scenario: Switch documents
- **WHEN** a user creates a second document and returns to the first
- **THEN** its text, selection, undo history and scroll position remain independent

### Requirement: Independent rendering
Notes SHALL accept input independently of hidden log rendering and pending syntax work.

#### Scenario: Busy target
- **WHEN** a user pauses Logs, opens Notes, pastes a large document and types while logs arrive
- **THEN** input appears before analysis completes, incoming lines cause no editor redraw or hidden log layout, and returning to Logs restores the retained reading position with buffered lines available on resume

### Requirement: Explicit text transfer
Send to Notes SHALL copy selected log entries into the editable Notes document in source order, preserving each entry's timestamp and service label (when present) alongside its message.

#### Scenario: Send selected logs to Notes with timestamp and label
- **WHEN** the user sends one or more selected log entries (or a log entry with surrounding context) to Notes
- **THEN** each transferred line includes its formatted timestamp and service label (for example `[20:33:36.163] [rest-api] ...`) before the log message in source order

#### Scenario: Clear source
- **WHEN** the user sends two entries, clears Logs and switches targets
- **THEN** both transferred entries remain editable in the document without a live connection to the source

### Requirement: Automatic mixed syntax
Notes SHALL highlight recognized regions independently and leave uncertain text editable as plain text.

#### Scenario: Mixed paste
- **WHEN** prose surrounds JSON, SQL, Mongoose find calls, Prisma findMany, Sequelize findAll, TypeORM findBy and an error stack
- **THEN** JSON keys and values, SQL keywords and literals, query methods and operators, error names and frame locations are distinguished inline without changing the source

#### Scenario: Edit during recognition
- **WHEN** an edit breaks a recognized block before analysis finishes
- **THEN** stale results cannot replace current styling or move the caret and adjacent valid blocks remain recognizable

### Requirement: Lossless folding
Notes SHALL offer inline collapse and expansion for nested JSON containers, SQL statements and subqueries, Mongoose and ORM calls, and error stacks.

#### Scenario: Copy collapsed content
- **WHEN** a user collapses each supported block and copies the whole document
- **THEN** the clipboard includes all hidden text exactly and expanding restores the original lines

#### Scenario: Find hidden text
- **WHEN** Find selects a match inside a fold
- **THEN** the enclosing folds expand to reveal the editable match

### Requirement: Durable notes
Notes SHALL preserve existing saved entries and autosave document edits locally.

#### Scenario: Upgrade and quit
- **WHEN** a user opens saved scratch and captured entries, edits one and immediately quits and reopens
- **THEN** the latest edit survives alongside original titles, annotations, tags, context and untouched messages

### Requirement: Full-width Notes editor layout
The Notes text editor and its text container SHALL continuously match the full available width of the Notes pane across initial mount, Logs/Notes tab switches, and window resizes.

#### Scenario: Sending logs to Notes fills the available pane width
- **WHEN** the user sends log lines to Notes and the Console switches to the Notes tab
- **THEN** the Notes editor spans the full available width beside the line-number ruler and wraps long lines at the viewport right edge rather than a fixed or stale narrower width

#### Scenario: Resizing the Console window updates Notes wrapping width
- **WHEN** the user widens or narrows the Console window while viewing Notes
- **THEN** the Notes text container resizes to match the new pane width immediately

### Requirement: AI-ready Notes export with instructions
When copying or exporting Notes for AI, the system SHALL include concise AI debugging instructions alongside the note content (including preserved log timestamps and service labels) so the pasted or launched bundle is immediately actionable by an AI assistant.

#### Scenario: Copying Notes for AI after sending logs
- **WHEN** the user sends timestamped, service-labeled logs to Notes and triggers Export to AI or Copy as Markdown
- **THEN** the generated Markdown bundle includes the preserved timestamps and service labels together with an AI instruction section guiding analysis of the captured logs and notes
