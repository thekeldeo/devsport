# Proposal

## Why

Creating and editing Saved Projects inside the narrow menu bar popover is cramped and lacks room for multi-process organization. Moving project creation and management into the Desktop App (`DevBar Console`), alongside multi-select, drag-and-drop, right-click context menus, and process ignore/hide controls, makes organizing local dev processes fast and ergonomic while keeping the menu bar popover focused as a lightweight quick launcher.

## What Changes

- **Menu Bar Popover simplified to Quick Launcher**:
  - Keep displaying Saved Projects with `Start All`, `Stop All`, `Start`, `Stop`, and `Logs` actions.
  - Remove the `+ Project` menu (`New Project...`, `Import mprocs.yaml...`), `.sheet(item: $store.activeSavedProjectDraft)`, per-project `...` menu (`Edit...`, `Export mprocs.yaml...`, `Delete`), and per-history-row `+` (`New Project...` / `Add to...`) menu from `MenuBarPopoverView`.
- **Desktop App Saved Projects Management**:
  - Add a **Saved Projects** section at the top of the `ProcessConsoleWindowView` sidebar showing both running and stopped saved processes.
  - Add a `+ Project` menu (`New Project...`, `Import mprocs.yaml...`) and `.sheet(item: $store.activeSavedProjectDraft)` hosting `SavedProjectEditorView` in the Desktop App.
  - Selecting a single running saved process opens its live log console; selecting a stopped saved process displays its configuration, a `Start` action, and any retained supervised logs.
- **Desktop App Multi-Selection & Bulk Actions**:
  - Upgrade the sidebar `List` from single-select to multi-select (`Set<ConsoleSidebarItem>`) with native macOS Cmd-click and Shift-click.
  - When 2+ items are selected, render a Bulk Actions view in the detail pane (`Create Project from Selection...`, `Add to Project`, `Start` / `Stop` / `Terminate`, `Remove from Project`, `Ignore`).
- **In-App Drag & Drop**:
  - Drag one or more live processes onto a Saved Project to add them (deduplicated).
  - Drag one or more saved processes onto another Saved Project to move them between projects.
  - Drag a saved process within the same Saved Project to reorder processes.
- **Right-Click Context Menus & Ignore/Hide (Replacing Delete on Live Items)**:
  - Add context menus on Saved Project headers, saved process rows, and live process/container rows (applying to the full selection when right-clicking within a multi-selection).
  - Removing a saved process (via context menu, bulk bar, or `Delete`/`Backspace` key) removes it from its Saved Project; deleting a Saved Project is available from its header context menu.
  - Pressing `Delete`/`Backspace` or choosing **Ignore** on live processes/containers hides them via persistent `IgnoredProcessRule` entries in `AppPreferences` rather than terminating them, with a `Show Ignored` toggle/un-ignore flow in the Console sidebar and an Ignored Processes section in `SettingsView`.

## Capabilities

### New Capabilities
- `desktop-project-management`: Creating, importing, editing, exporting, deleting, reordering, and moving Saved Projects and their processes in the Desktop App while keeping the Menu Bar popover as a quick launcher.
- `console-sidebar-interactions`: Multi-selection, bulk actions, in-app drag-and-drop, right-click context menus, saved-process removal, and persistent live-process ignore/hide management in the Desktop App sidebar.

### Modified Capabilities
<!-- No existing durable specs exist under openspec/specs/ yet. -->

## Impact

- **Models (`DevBarCore`)**: `DomainModels.swift` (`AppPreferences.ignoredProcessRules`), `ProcessConsoleModels.swift` (`ConsoleSidebarItem`, `IgnoredProcessRule`, `ConsoleDragPayload`), `SavedProjectModels.swift`.
- **Store (`DevBarCore`)**: `RuntimeStore.swift` (multi-selection state, Saved Project move/reorder/bulk-create helpers, ignore/un-ignore persistence and filtering in `consoleRuntimeLayout`).
- **Views (`DevBarApp`)**: `MenuBarPopoverView.swift`, `ProcessConsoleWindowView.swift`, `SettingsView.swift`.
- **Tests (`DevBarCoreTests`)**: Unit tests covering ignore rule matching/persistence, Saved Project move/reorder/deduplication, and `consoleRuntimeLayout` filtering.
