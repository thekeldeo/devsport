# console-sidebar-group-selection Specification

## Purpose

Defines selectable multi-item group headers and single-item group flattening for the Desktop App Console sidebar's **Workspaces** and **Other** sections.

## Requirements

### Requirement: Multi-item group headers select child items
In the Console sidebar's **Workspaces** and **Other** sections, clicking the body of a group header with 2 or more visible items SHALL select all child processes and containers in that group.

#### Scenario: Plain click selects all children
- **WHEN** the user plain-clicks a multi-item Workspaces or Other group header
- **THEN** the selection is replaced with all child items of that group and the bulk actions detail view is displayed

#### Scenario: Cmd-click or Shift-click adds or toggles children
- **WHEN** the user Cmd-clicks or Shift-clicks a multi-item group header whose children are not all selected
- **THEN** all child items of that group are added to the existing selection
- **WHEN** the user Cmd-clicks a multi-item group header whose children are already all selected
- **THEN** all child items of that group are removed from the selection while keeping any other selected items

#### Scenario: Disclosure chevron toggles expansion independently
- **WHEN** the user clicks the disclosure chevron on a multi-item group header
- **THEN** the group expands or collapses without modifying the current sidebar selection

### Requirement: Group headers indicate full and partial selection state
Multi-item group headers in **Workspaces** and **Other** SHALL visually distinguish between no selection, partial selection, and full selection of their child items, including when the group is collapsed.

#### Scenario: Visual selection highlight reflects child selection
- **WHEN** all child items of a group are selected
- **THEN** the group header displays a full-selection highlight even if the group is collapsed
- **WHEN** some but not all child items of a group are selected
- **THEN** the group header displays a partial-selection highlight

### Requirement: Group headers support context menus, drag-and-drop, and Delete key
Multi-item group headers in **Workspaces** and **Other** SHALL support right-click context menus, drag-and-drop onto Saved Projects, and Delete/Backspace ignore actions over their child items.

#### Scenario: Context menu operates on group children or active selection
- **WHEN** the user right-clicks a multi-item group header whose children are all already selected
- **THEN** the context menu actions apply to the full current selection
- **WHEN** the user right-clicks a multi-item group header whose children are not all selected
- **THEN** the context menu actions apply to all child items of that group

#### Scenario: Dragging a group header adds host processes to a Saved Project
- **WHEN** the user drags a multi-item group header onto a Saved Project
- **THEN** the host processes in the dragged payload are added to that Saved Project

#### Scenario: Delete key ignores selected live items from a selected group
- **WHEN** the user selects a multi-item group header and presses Delete or Backspace
- **THEN** all selected live child processes and containers are ignored via persistent ignore rules

### Requirement: Single-item groups flatten directly to top-level rows
When a **Workspaces** or **Other** group has exactly 1 visible item, the Console sidebar SHALL render that single process or container directly as a top-level selectable row without a collapsible group header.

#### Scenario: Single-item Workspaces group flattens with folder context
- **WHEN** a Workspaces project group has exactly 1 visible process or container
- **THEN** the sidebar renders that item directly as a top-level row displaying the folder title and optional git branch without a group header

#### Scenario: Single-item Other group flattens with app or compose context
- **WHEN** an Other group has exactly 1 visible process or container
- **THEN** the sidebar renders that item directly as a top-level row, showing the app title when it differs from the process name or the compose project context for containers

#### Scenario: Clicking a flattened row opens its log console
- **WHEN** the user clicks a flattened single-item row
- **THEN** that single process or container is selected and its live log console opens immediately

#### Scenario: Flattening adapts dynamically to search and ignore filters
- **WHEN** search or ignore filtering reduces a multi-item group to 1 visible item
- **THEN** the group renders as a single flattened top-level row, and returns to a selectable group header when 2 or more items become visible again

### Requirement: Saved Projects remain unflattened with project headers
Groups in the **Saved Projects** section SHALL always render with their Saved Project headers regardless of process count.

#### Scenario: Single-process Saved Project retains its project header
- **WHEN** a Saved Project contains 0 or 1 process
- **THEN** the sidebar continues to render the collapsible Saved Project header with Start All / Stop All, drop target, and project context menu
