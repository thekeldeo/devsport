# console-sidebar-interactions Specification

## Purpose

Enables multi-selection, bulk actions, in-app drag-and-drop, right-click context menus, saved-process removal, and persistent live-process ignoring in the Desktop App sidebar.

## Requirements

### Requirement: Sidebar supports multi-selection and bulk actions
The Desktop App sidebar SHALL support native macOS multi-selection (Cmd-click and Shift-click) across saved processes, live host processes, and containers, and SHALL display a Bulk Actions view in the detail pane when two or more items are selected.

#### Scenario: Multi-selecting two or more items displays bulk actions
- **WHEN** the user selects two or more items in the Desktop App sidebar
- **THEN** the detail pane shows the count of selected items and context-appropriate bulk actions including `Create Project from Selection...`, `Add to Project`, `Start` / `Stop` / `Terminate`, `Remove from Project`, and `Ignore`

### Requirement: In-app drag-and-drop organizes processes into Saved Projects
The Desktop App sidebar SHALL support dragging one or more live processes onto a Saved Project to add them (deduplicated), dragging one or more saved processes onto another Saved Project to move them, and dragging a saved process within the same Saved Project to reorder it.

#### Scenario: Dragging live processes onto a Saved Project adds them
- **WHEN** the user drags one or more selected live host processes onto a Saved Project header or section
- **THEN** each dragged process is converted to a saved process definition and added to the target Saved Project without creating duplicates

#### Scenario: Dragging saved processes onto another Saved Project moves them
- **WHEN** the user drags one or more saved processes from Project A onto Project B
- **THEN** those processes are removed from Project A and appended to Project B

#### Scenario: Dragging a saved process within its own project reorders it
- **WHEN** the user drags a saved process onto another process row within the same Saved Project
- **THEN** the project's process list is reordered accordingly and persisted

### Requirement: Right-click context menus expose row and multi-selection actions
The Desktop App sidebar SHALL provide right-click context menus on Saved Project headers, saved process rows, and live process/container rows, applying row actions to the entire selection when the clicked row is part of a multi-selection.

#### Scenario: Right-clicking a selected live process applies actions to the selection
- **WHEN** the user selects three live processes and right-clicks one of them
- **THEN** the context menu offers `Create Project from Selection...`, `Add to Project`, `Ignore`, `Terminate`, and workspace launcher actions applying to the selection

### Requirement: Delete removes saved processes and ignores live processes
Pressing `Delete` or `Backspace` (or choosing `Remove from Project` / `Ignore`) SHALL remove selected saved processes from their Saved Project, and SHALL persistently ignore selected live processes or containers without terminating them.

#### Scenario: Pressing Delete on a saved process removes it from the project
- **WHEN** the user selects one or more saved processes and presses `Delete` or chooses `Remove from Project`
- **THEN** the processes are removed from their Saved Project without affecting any running OS process unless explicitly stopped

#### Scenario: Pressing Delete or choosing Ignore on a live process hides it persistently
- **WHEN** the user selects one or more live processes or containers and presses `Delete` or chooses `Ignore`
- **THEN** the running OS processes or containers are NOT terminated, persistent ignore rules are saved to preferences, and matching items are hidden from the default sidebar view

### Requirement: Ignored processes can be inspected and un-ignored
The Desktop App and Settings SHALL allow users to view ignored process rules, temporarily reveal ignored items in the sidebar, and un-ignore individual rules or clear all ignore rules.

#### Scenario: Revealing and un-ignoring an ignored process in the Desktop App
- **WHEN** one or more ignore rules exist and the user toggles `Show Ignored` in the sidebar toolbar
- **THEN** matching live items appear in the sidebar with an `Ignored` badge and an `Un-ignore` context menu action that removes the ignore rule
