# Tasks

## 1. Core Group Selection & Flattening Models (DevBarCore)

- [x] 1.1 Add `ConsoleGroupSelectionState` (`none`, `partial`, `all`), `RuntimeGroup.consoleSidebarItems: [ConsoleSidebarItem]`, and `RuntimeGroup.shouldFlattenInConsoleSidebar: Bool` (`consoleItemCount == 1`) in `Sources/DevBarCore/Models/RuntimeGroupModels.swift`, and verify with unit tests in `Tests/DevBarCoreTests/RuntimeGroupLayoutTests.swift` covering empty, 1-item, and multi-item groups (processes and containers).
- [x] 1.2 Add `selectConsoleGroup(_ group: RuntimeGroup, additive: Bool = false)` and `consoleGroupSelectionState(_ group: RuntimeGroup) -> ConsoleGroupSelectionState` in `Sources/DevBarCore/Store/RuntimeStore.swift`, and verify with unit tests in `Tests/DevBarCoreTests/RuntimeStoreConsoleTests.swift` covering plain replace selection, additive union, Cmd-toggle deselection, empty group no-op, and `.none` / `.partial` / `.all` states.

## 2. Console Sidebar UI (DevBarApp)

- [x] 2.1 Refactor `ProcessConsoleWindowView.swift` sidebar **Workspaces** and **Other** rendering into unified `Section` containers that flatten `shouldFlattenInConsoleSidebar` groups into top-level selectable rows with compact `FlattenedGroupContext` (folder title + optional git branch for `.project`, app title when different from process name for `.app`, existing project context for containers) while keeping **Saved Projects** headers unchanged.
- [x] 2.2 Make multi-item (`consoleItemCount >= 2`) **Workspaces** and **Other** group headers selectable in `ProcessConsoleWindowView.swift` with an independent disclosure chevron toggle, full-width header body selection (`NSEvent.modifierFlags` for Cmd/Shift additive/toggle), `.all`/`.partial` visual highlight (including when collapsed), indented child rows when expanded, `.draggable(dragPayload(forGroup:))`, and `.contextMenu` over `effectiveContextItems(forGroup:)`.

## 3. Integration Verification

- [x] 3.1 Run `swift test` and `swift build` across the workspace and verify all existing and newly added tests pass without warnings or errors.
