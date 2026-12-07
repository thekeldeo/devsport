# Design

## Context

See `proposal.md` for motivation and `specs/console-sidebar-group-selection/spec.md` for behavioral requirements.

Currently in `ProcessConsoleWindowView.swift`, each `RuntimeGroup` in **Workspaces** and **Other** is rendered as a SwiftUI `Section` whose `header:` is a single `Button` that toggles `store.toggleGroup(group.id, kind: group.kind)`. Because `Section` headers are not tagged in `List(selection: $store.selectedConsoleItems)`, users cannot select a folder/group, drag a folder onto a Saved Project, or right-click a folder to act on its processes. Furthermore, a folder or app group with only 1 process still renders a collapsible header above a single row.

## Goals / Non-Goals

**Goals:**
- Allow selecting all child items of a multi-item (`consoleItemCount >= 2`) **Workspaces** or **Other** group by clicking its header, with full/partial visual selection state, Cmd/Shift additive/toggle selection, right-click context menu, and drag-and-drop.
- Flatten single-item (`consoleItemCount == 1`) **Workspaces** and **Other** groups into direct top-level rows with compact folder/app/compose context.
- Reuse existing `RuntimeStore.selectedConsoleItems`, `multiSelectionDetailView`, `SelectionSummary`, and `onDeleteCommand` without duplicating bulk-action logic.

**Non-Goals:**
- Changing `MenuBarPopoverView` layout or menu bar group headers.
- Changing **Saved Projects** headers or flattening single-process Saved Projects.
- Introducing a new `ConsoleSidebarItem.folder` enum case.

## Decisions

### 1. Keep `ConsoleSidebarItem` unchanged and use children-based selection
Add `ConsoleGroupSelectionState` (`none`, `partial`, `all`), `RuntimeGroup.consoleSidebarItems: [ConsoleSidebarItem]`, and `RuntimeGroup.shouldFlattenInConsoleSidebar: Bool` (`consoleItemCount == 1`) to `Sources/DevBarCore/Models/RuntimeGroupModels.swift`.
Add `selectConsoleGroup(_ group: RuntimeGroup, additive: Bool = false)` and `consoleGroupSelectionState(_ group: RuntimeGroup) -> ConsoleGroupSelectionState` to `Sources/DevBarCore/Store/RuntimeStore.swift`.

- **Rationale**: Selecting a folder selects its child `ConsoleSidebarItem`s directly in `selectedConsoleItems`. This automatically drives `multiSelectionDetailView`, `SelectionSummary`, `onDeleteCommand` (Delete to ignore), and `pruneStaleConsoleSelection` without needing synthetic folder cases in `ConsoleSidebarItem` or `ConsoleDragPayload`.
- **Alternative considered**: Adding `ConsoleSidebarItem.folder(RuntimeGroupID)` — rejected because it would require expanding every switch over `ConsoleSidebarItem` across selection, drag-and-drop, pruning, and detail views, and would create ambiguity between selecting a folder vs. selecting all its children.

### 2. Render Workspaces and Other groups as rows inside unified `Section` containers
In `ProcessConsoleWindowView.swift`, render **Workspaces** inside a single `Section` (when `!layout.projects.isEmpty`) and **Other** inside a single `Section` (when `!layout.other.isEmpty`), instead of one `Section` per `RuntimeGroup`.

For each `group` in a section:
- If `group.shouldFlattenInConsoleSidebar`: emit the single container or host process row directly as a tagged top-level row (`.tag(item)`, no leading indentation) with an optional `FlattenedGroupContext`.
- Otherwise (`consoleItemCount >= 2`): emit a non-tagged interactive group header row, followed by indented child rows (`.padding(.leading, 14)`) when `isExpanded` is true.
  - The group header splits its tap targets: a dedicated chevron `Button` calls `store.toggleGroup(group.id, kind: group.kind)`, and the header body `Button` reads `NSEvent.modifierFlags` (`.command` or `.shift` → `additive: true`; otherwise `additive: false`) and calls `store.selectConsoleGroup(group, additive: additive)`.
  - Selection highlight is driven by `store.consoleGroupSelectionState(group)`: `.all` uses a stronger accent background/border, `.partial` uses a subtle accent tint, and `.none` is clear.
  - The group header attaches `.draggable(dragPayload(forGroup: group))` and `.contextMenu { liveItemsContextMenu(for: effectiveContextItems(forGroup: group)) }`.

- **Rationale**: Keeping group headers as non-tagged `List` rows lets them stay visually aligned with flattened top-level rows, receive `.draggable` and `.contextMenu` modifiers reliably, and avoid SwiftUI `Section` header styling constraints.

### 3. Compact group context on flattened rows
Define a lightweight `FlattenedGroupContext` (`iconName`, `title`, `branch`) in `ProcessConsoleWindowView.swift` and pass it optionally into `processSidebarRow(_:groupContext:)` and `containerSidebarRow(_:groupContext:)`.
- For `.project` groups: show folder icon, `group.title`, and optional `group.folder?.worktree?.branch`.
- For `.app` groups: show app title only when it differs case-insensitively from `proc.name` (avoiding redundant `"Finder • Finder"` labels).
- For `.compose` containers: `containerSidebarRow` already displays `projectName`.

### 4. Modifier-key handling on group header clicks
Read `NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)` inside the group header body `Button` action. If `.command` or `.shift` is pressed, call `selectConsoleGroup(group, additive: true)` (which removes all group children if `.all` are already selected, or unions them otherwise); otherwise call `selectConsoleGroup(group, additive: false)`.

## Risks / Trade-offs

- **Non-tagged header hit-testing in `List`** → Ensure the header body `Button` uses `.buttonStyle(.plain)` and `.contentShape(Rectangle())` spanning the full row width so clicking empty space to the right of the group title still selects the group.
- **Collapsed group selection visibility** → When a selected group is collapsed, SwiftUI `List` has no visible tagged child rows selected; the header's `.all` / `.partial` accent background highlight ensures the user always sees which collapsed group is selected.
- **Dynamic transition between flattened and grouped** → Search or ignore filtering can change a group's `consoleItemCount` between `1` and `>= 2`; computing `shouldFlattenInConsoleSidebar` from the filtered `RuntimeGroup` ensures the UI transitions automatically without extra state.
