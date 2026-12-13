# Spec Delta

## Purpose

Turns the Console Notes tab into a persistent developer scratchpad and organized debugging workspace supporting manual and clipboard-pasted notes, disk persistence across restarts, collapsible cards, tagging, and facet filtering.

## ADDED Requirements

### Requirement: Creating freeform and clipboard-pasted scratchpad notes
The Console **Notes** tab SHALL allow developers to create freeform scratchpad notes or paste raw text directly as a new note, automatically detecting and formatting JSON, SQL, and developer encodings inside scratchpad content.

#### Scenario: Creating a new freeform scratchpad note
- **WHEN** the user clicks **New Note** in the Notes toolbar (or empty state) and enters text or a pasted payload
- **THEN** a scratchpad note card is added to Notes with an editable title/annotation and editable body
- **AND** if the body contains valid JSON or SQL, the inspector automatically formats and syntax-highlights it just like a log-captured note

#### Scenario: Pasting clipboard contents directly as a note
- **WHEN** the user clicks **Paste as Note** (or uses the Notes paste shortcut while not focused inside a text input) and the system clipboard contains non-empty text
- **THEN** the system immediately creates a new scratchpad note populated with the clipboard text and runs structured JSON/SQL and decoder parsing asynchronously

#### Scenario: Editing a scratchpad note body re-parses structured content
- **WHEN** the user edits the raw content of a scratchpad note
- **THEN** the structured JSON/SQL preview and inline decoders update to reflect the edited content without blocking the main thread

### Requirement: Persisting Console Notes across application restarts
The system SHALL persist saved Console Notes (both log-captured snapshots and scratchpad notes, along with their annotations, tags, collapsed state, and surrounding context) to local application storage so they survive application restarts.

#### Scenario: Restoring saved notes on application launch
- **WHEN** the user saves log notes or creates scratchpad notes, edits annotations or tags, quits DevBar, and relaunches the application
- **THEN** all previously saved notes are restored in the **Notes** tab with their original order, metadata, annotations, tags, collapsed states, and formatted payloads

#### Scenario: Recovering gracefully from missing or corrupted notes storage
- **WHEN** the local notes persistence file does not yet exist or contains invalid JSON data on launch
- **THEN** the application starts cleanly with an empty Notes list without crashing or losing other user preferences

#### Scenario: Clearing or deleting notes updates persisted storage
- **WHEN** the user deletes an individual note or activates **Clear Notes**
- **THEN** the updated notes collection is persisted atomically to disk so removed notes do not reappear on the next launch

### Requirement: Collapsible note cards, tags, and facet filtering
The Console **Notes** tab SHALL support collapsing note cards to compact summaries, assigning lightweight tags to notes, and filtering notes by service, payload kind, severity, and tag alongside text search.

#### Scenario: Collapsing and expanding individual or all note cards
- **WHEN** the user toggles collapse on a note card (or triggers **Collapse All** / **Expand All** in the Notes toolbar)
- **THEN** collapsed cards render a compact single-line summary (timestamp, service/scratchpad badge, tags, annotation or message preview) while preserving their full content on expand

#### Scenario: Assigning and removing tags on a note
- **WHEN** the user adds a preset tag (such as `Bug`, `Slow`, `Before`, `After`) or a custom tag to a note card
- **THEN** the tag appears as a badge on the card, is searchable via the Notes search field, and can be removed with one click

#### Scenario: Filtering notes by service, payload kind, severity, and tag
- **WHEN** the user activates one or more Notes toolbar filters (for example, service `api`, payload kind `JSON`, severity `Error`, or tag `Bug`) in combination with a search query
- **THEN** only notes matching all active filters and the search query are displayed, the toolbar count reflects `<visible> of <total> notes`, and a one-click **Reset Filters** control clears active filters without affecting live Logs tab filters
