# Proposal

## Why

In `ProcessConsoleWindowView`, **Workspaces** and **Other** group headers currently only toggle expand/collapse and cannot be selected to act on all processes in a folder or app group at once. Additionally, folders or app groups containing only a single process add unnecessary visual nesting and require an extra disclosure row before reaching the process itself.

## What Changes

- **Selectable Multi-Item Group Headers**:
  - Make **Workspaces** and **Other** group headers with 2+ items (`consoleItemCount >= 2`) selectable in the Console sidebar.
  - Clicking the group header body selects all child processes/containers of that group in `RuntimeStore.selectedConsoleItems` (replacing prior selection on plain click; adding or toggling on Cmd/Shift-click), opening the multi-selection bulk actions detail view.
  - Show visual selection state (full or partial) on the group header, including when the group is collapsed.
  - Support right-click context menus and drag-and-drop onto Saved Projects for all child items of a group header, while keeping the disclosure chevron button dedicated to toggling expand/collapse independently.
- **Single-Process Group Flattening**:
  - When a **Workspaces** or **Other** group has exactly 1 visible item (`consoleItemCount == 1`), display that single process or container directly as a top-level selectable row without a collapsible group header.
  - Preserve compact folder/group context on flattened rows (folder title and optional git branch for `.project` groups; app title when it differs from process name for `.app` groups; project context for `.compose`/`.project` containers).
- **Saved Projects Unchanged**:
  - Keep **Saved Projects** always rendered with their project headers (including Start All / Stop All, drop targets, and project context menus), even when a Saved Project contains only 1 process.

## Capabilities

### New Capabilities
- `console-sidebar-group-selection`: Covers selectable multi-item group headers (selecting/toggling child items, full/partial visual selection state, context menu, drag-and-drop) and flattening single-item groups into direct top-level rows in the Desktop App Console sidebar's **Workspaces** and **Other** sections.

### Modified Capabilities
<!-- No existing durable specs exist under openspec/specs/ yet. -->

## Impact

- **DevBarCore**:
  - `Sources/DevBarCore/Models/RuntimeGroupModels.swift`: Add `ConsoleGroupSelectionState`, `RuntimeGroup.consoleSidebarItems`, and `RuntimeGroup.shouldFlattenInConsoleSidebar`.
  - `Sources/DevBarCore/Store/RuntimeStore.swift`: Add `selectConsoleGroup(_:additive:)` and `consoleGroupSelectionState(_:)`.
- **DevBarApp**:
  - `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift`: Render **Workspaces** and **Other** groups inside unified section containers, flattening single-item groups with compact group context and rendering multi-item groups with selectable headers (independent chevron toggle, selection highlight, drag-and-drop, context menu) and indented child rows.
- **Tests (`DevBarCoreTests`)**:
  - `Tests/DevBarCoreTests/RuntimeGroupLayoutTests.swift` and `Tests/DevBarCoreTests/RuntimeStoreConsoleTests.swift`: Unit tests for group item projection, single-item flattening predicate, group selection, additive/toggle behavior, and selection state calculation.
