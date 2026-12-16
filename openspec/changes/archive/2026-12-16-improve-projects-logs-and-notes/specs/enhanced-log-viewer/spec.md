# Spec Delta

## ADDED Requirements

### Requirement: Cross-line drag text selection in the log viewport
The system SHALL allow users to click and drag across one or more log rows in the virtualized log viewport to select arbitrary character ranges spanning multiple lines and copy the exact selected text.

#### Scenario: Drag-selecting text across multiple log lines
- **WHEN** the user presses the pointer inside a log row's text, drags across subsequent rows, and presses `Cmd+C` or chooses Copy
- **THEN** the viewport visually highlights the selected character span across all covered rows and copies the exact selected text joined by newlines to the clipboard

#### Scenario: Clicking without dragging preserves row selection
- **WHEN** the user clicks a log row (or uses `Cmd`-click / `Shift`-click) without dragging a text span
- **THEN** row selection behaves normally and any previous drag text selection is cleared

## MODIFIED Requirements

### Requirement: Multi-row selection and granular log copy
The system SHALL support selecting log text by dragging across lines as well as selecting log rows (`Click`, `Cmd`-click, `Shift`-click range, and `Cmd+C`), and SHALL provide a simplified Copy control in the log toolbar and row context menu.

#### Scenario: Copying selected rows with keyboard shortcut
- **WHEN** the user has an active drag text selection or selects multiple log rows using `Cmd`-click or `Shift`-click and presses `Cmd+C` or clicks Copy
- **THEN** the system copies the exact dragged text selection if present, otherwise copies only the selected log rows in chronological order

#### Scenario: Using toolbar Copy presets and per-row context menu
- **WHEN** the user uses the toolbar Copy control or right-clicks a log row
- **THEN** the primary `Copy` action copies the current selection (or visible logs / clicked row when nothing is selected), the toolbar limits secondary presets to essential options (`Copy Visible`, `Copy Errors Only`), and the row context menu presents a single primary `Copy` item (plus at most one structured-payload copy item when JSON or SQL is detected) alongside `Send to Notes`, `Send with Context (±5 lines)`, and `Send to AI...`
