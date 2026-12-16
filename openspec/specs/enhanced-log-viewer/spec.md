# enhanced-log-viewer Specification

## Purpose

Provides multi-service merged log streaming, search highlighting with Find and Filter modes, inline JSON and SQL parsing, granular log selection and copying, and AI agent log handoff in the DevBar Desktop Console.

## Requirements

### Requirement: Multi-service merged log streaming
When two or more running services, containers, or project items are selected in the Console sidebar, the system SHALL stream and interleave their logs concurrently into a single chronological log feed with a color-coded service badge on each row.

#### Scenario: Selecting multiple running services
- **WHEN** the user selects two or more running processes or containers in the Console sidebar (or clicks a Saved Project or folder group header)
- **THEN** the detail pane displays a compact bulk-action header alongside an interleaved live log stream tagged with each service's color-coded badge

#### Scenario: Including retained logs for stopped saved processes
- **WHEN** a multi-selection includes a stopped Saved Project process that has retained supervised logs
- **THEN** those retained logs are included in the merged log stream alongside live streams from running targets

### Requirement: Per-service mute and unmute chips in multi-service mode
In multi-service mode, the detail header SHALL display a clickable chip for each selected service so users can temporarily mute or unmute its log entries without changing the sidebar selection.

#### Scenario: Muting a noisy service
- **WHEN** the user clicks a service chip in the multi-service header to mute it
- **THEN** log entries from that service are hidden from the visible stream while the service remains selected and other services continue streaming

#### Scenario: Unmuting a muted service
- **WHEN** the user clicks a muted service chip again
- **THEN** log entries from that service immediately reappear in the visible stream

### Requirement: Search substring highlighting and Find vs Filter modes
When a search query is entered in the log toolbar, the system SHALL highlight every case-insensitive occurrence of the query across visible log rows and expanded structured blocks, and allow toggling between Filter mode and Find mode with match navigation.

#### Scenario: Highlighting matches in Filter mode
- **WHEN** the user enters a search query while Filter mode is active
- **THEN** only rows matching the query in message, subsystem, category, source, or service label are shown, and every matching substring is visually highlighted

#### Scenario: Preserving context in Find mode with Prev and Next navigation
- **WHEN** the user switches to Find mode with a non-empty search query
- **THEN** all log rows remain visible with every match highlighted, a total match count is displayed, and clicking Prev or Next jumps and scrolls to the previous or next match

### Requirement: Inline JSON detection and formatting
The system SHALL detect both full-line and embedded valid JSON objects or arrays in log messages, display a clickable `{JSON}` pill on matching rows, and expand a formatted, syntax-colored block inline beneath the row when toggled.

#### Scenario: Expanding an embedded JSON payload inline
- **WHEN** a log message contains a valid JSON object or array (such as `INFO payload={"user":{"id":1}}`) and the user clicks its `{JSON}` pill
- **THEN** a max-height scrollable, syntax-colored pretty-printed JSON block expands directly beneath that log row with Copy Formatted and Copy Raw actions

#### Scenario: Ignoring invalid JSON-like text
- **WHEN** a log message contains braces or brackets that are not valid JSON
- **THEN** no `{JSON}` pill is shown and the log line renders normally

### Requirement: Inline SQL detection and formatting
The system SHALL detect SQL statements (`SELECT`, `INSERT`, `UPDATE`, `DELETE`, `WITH`, `CREATE`, `ALTER`, `DROP`) in log messages, display a clickable `SQL` pill on matching rows, and expand a formatted, syntax-colored SQL block inline beneath the row when toggled.

#### Scenario: Expanding an embedded SQL query inline
- **WHEN** a log message contains a SQL query (such as `DEBUG Executed: SELECT id, name FROM users WHERE active = true`) and the user clicks its `SQL` pill
- **THEN** a max-height scrollable, syntax-colored formatted SQL block with clause line breaks expands directly beneath that log row with Copy Formatted and Copy Raw actions

### Requirement: Multi-row selection and granular log copy
The system SHALL support selecting log text by dragging across lines as well as selecting log rows (`Click`, `Cmd`-click, `Shift`-click range, and `Cmd+C`), and SHALL provide a simplified Copy control in the log toolbar and row context menu.

#### Scenario: Copying selected rows with keyboard shortcut
- **WHEN** the user has an active drag text selection or selects multiple log rows using `Cmd`-click or `Shift`-click and presses `Cmd+C` or clicks Copy
- **THEN** the system copies the exact dragged text selection if present, otherwise copies only the selected log rows in chronological order

#### Scenario: Using toolbar Copy presets and per-row context menu
- **WHEN** the user uses the toolbar Copy control or right-clicks a log row
- **THEN** the primary `Copy` action copies the current selection (or visible logs / clicked row when nothing is selected), the toolbar limits secondary presets to essential options (`Copy Visible`, `Copy Errors Only`), and the row context menu presents a single primary `Copy` item (plus at most one structured-payload copy item when JSON or SQL is detected) alongside `Send to Notes`, `Send with Context (±5 lines)`, and `Send to AI...`

### Requirement: AI agent log export and CLI launch
The system SHALL provide an AI handoff menu that copies a structured Markdown bundle for AI agents and launches detected local AI CLI tools in the user's preferred terminal inside the service working directory.

#### Scenario: Copying a structured AI context bundle
- **WHEN** the user chooses Copy for AI from the log toolbar or row context menu
- **THEN** the clipboard receives a Markdown document containing selected service metadata (name, PID or container, command, working directory, ports), active log filters, and the selected logs (or up to the most recent 500 visible lines with a truncation notice if none are selected)

#### Scenario: Launching an installed AI CLI with log context
- **WHEN** the user chooses an installed AI CLI (such as Claude Code, Codex, Gemini CLI, or OpenCode) from the AI menu
- **THEN** the system writes the Markdown bundle to a temporary file with owner-only (`0600`) permissions and opens the user's preferred terminal in the service's working directory running the CLI referencing that file

#### Scenario: Handling unsupported terminal or missing CLI
- **WHEN** no supported AI CLI is detected on the system or the preferred terminal cannot accept a launch command
- **THEN** the user is informed clearly and the Copy for AI clipboard bundle remains available

### Requirement: Bounded structured content detection for high-noise logs
The system SHALL keep inline JSON and SQL badge detection bounded per log line so common bracketed log prefixes and large non-JSON payloads do not delay log rendering or badge updates during process switching and scrolling.

#### Scenario: Log lines with bracketed timestamps or service tags
- **WHEN** visible log lines contain bracketed non-JSON text such as timestamps or runner tags (for example `[13/Dec/2026:12:00:00 +0000]` or `[nodemon]`)
- **THEN** the lines render without showing a JSON pill and without queuing unnecessary structured-payload parsing work

#### Scenario: Large non-JSON object dumps in log lines
- **WHEN** a log line contains a large deeply nested non-JSON payload (such as an unquoted JavaScript object dump)
- **THEN** badge detection terminates within bounded scanning work and renders the line normally without stalling badge updates for neighboring valid JSON or SQL rows

### Requirement: Optional Porthole attribution comment in AI exports
When export attribution is enabled in preferences (enabled by default, opt-out in Settings), `Copy for AI` and Notes AI Markdown exports SHALL include a subtle HTML comment (`<!-- Captured via Porthole Console ... -->`) immediately following the leading `# Porthole Log Context` or `# Porthole Console Notes` heading so pasted GitHub/PR/chat output preserves the H1 opening while crediting Porthole; when disabled in Settings, the comment SHALL be omitted.

#### Scenario: Copying log context for AI with attribution enabled by default
- **WHEN** the user triggers Copy for AI for `acme-api` listening on `:8080` (with optional Git branch metadata) while export attribution is enabled
- **THEN** the Markdown bundle begins with `# Porthole Log Context`, contains a `<!-- Captured via Porthole Console (acme-api :8080...) -->` comment line immediately after the heading, and preserves all service metadata, filters, and logs

#### Scenario: Exporting Console Notes or disabling export attribution in Settings
- **WHEN** the user disables export attribution in Settings and runs Copy for AI or Export to AI for Console Notes
- **THEN** the exported Markdown omits the `<!-- Captured via Porthole Console ... -->` HTML comment while keeping `# Porthole Log Context` or `# Porthole Console Notes` intact

### Requirement: Cross-line drag text selection in the log viewport
The system SHALL allow users to click and drag across one or more log rows in the virtualized log viewport to select arbitrary character ranges spanning multiple lines and copy the exact selected text.

#### Scenario: Drag-selecting text across multiple log lines
- **WHEN** the user presses the pointer inside a log row's text, drags across subsequent rows, and presses `Cmd+C` or chooses Copy
- **THEN** the viewport visually highlights the selected character span across all covered rows and copies the exact selected text joined by newlines to the clipboard

#### Scenario: Clicking without dragging preserves row selection
- **WHEN** the user clicks a log row (or uses `Cmd`-click / `Shift`-click) without dragging a text span
- **THEN** row selection behaves normally and any previous drag text selection is cleared
