# Spec Delta

## ADDED Requirements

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

## MODIFIED Requirements

### Requirement: Explicit text transfer
Send to Notes SHALL copy selected log entries into the editable Notes document in source order, preserving each entry's timestamp and service label (when present) alongside its message.

#### Scenario: Send selected logs to Notes with timestamp and label
- **WHEN** the user sends one or more selected log entries (or a log entry with surrounding context) to Notes
- **THEN** each transferred line includes its formatted timestamp and service label (for example `[20:33:36.163] [rest-api] ...`) before the log message in source order

#### Scenario: Clear source
- **WHEN** the user sends two entries, clears Logs and switches targets
- **THEN** both transferred entries remain editable in the document without a live connection to the source
