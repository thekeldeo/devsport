# Design

## Context

See [proposal.md](proposal.md) for motivation and [specs/](specs/) for behavioral requirements. Today:
- `MenuBarPopoverView` owns Saved Project creation (`+ Project` menu), `SavedProjectEditorView` sheet presentation, project `Edit / Export / Delete`, and history-row `+` project menus.
- `ProcessConsoleWindowView` uses a single-select `List(selection: $store.selectedConsoleTarget)` backed by `ConsoleTarget?` (`.hostProcess(pid:)` or `.container(...)`) and `consoleRuntimeLayout`, which only lists live folders, apps, and Docker Compose containers — Saved Projects are absent from the Desktop App sidebar.
- `AppPreferences` persists `savedProjects`, `portHistory`, and `groupExpansionOverrides`, with no concept of ignored live processes.

## Goals / Non-Goals

**Goals:**
- Keep `MenuBarPopoverView` as a fast quick-launch surface for Saved Projects and live/history items without project authoring sheets or management menus.
- Make `ProcessConsoleWindowView` the primary workspace for Saved Project creation, importing, editing, exporting, deletion, reordering, and process organization.
- Support native macOS multi-selection (`Set<ConsoleSidebarItem>`), bulk actions, in-app drag-and-drop, right-click context menus, and persistent process ignoring in `RuntimeStore` and `ProcessConsoleWindowView`.
- Preserve full backwards compatibility when decoding existing `AppPreferences` JSON.

**Non-Goals:**
- Dropping external folders/files from Finder onto the sidebar (deferred; in-app drag-and-drop only).
- Terminating OS processes on `Delete`/`Backspace` (replaced by persistent Ignore/Hide; termination remains explicit).
- Changing how `MenuBarPopoverView` renders History or Docker Compose rows beyond removing project-creation menus.

## Decisions

### 1. Unified Sidebar Selection Model (`ConsoleSidebarItem`)
- **Decision**: Introduce `ConsoleSidebarItem: Codable, Equatable, Hashable, Identifiable, Sendable` in `ProcessConsoleModels.swift` with cases:
  - `.savedProcess(projectID: UUID, processID: UUID)`
  - `.hostProcess(pid: Int32)`
  - `.container(containerID: String, projectName: String, serviceName: String)`
- **Store integration**: Add `selectedConsoleItems: Set<ConsoleSidebarItem> = []` on `RuntimeStore`. Keep `selectedConsoleTarget: ConsoleTarget?` synchronized for single-item log streaming:
  - When `selectedConsoleItems.count == 1`, resolve the single item to a `ConsoleTarget?` (for `.savedProcess`, resolve its live PID or live port container if running; `nil` if stopped) and update `selectedConsoleTarget`.
  - When `selectedConsoleItems.count != 1`, set `selectedConsoleTarget = nil` (stopping active log tailing when 0 or 2+ items are selected).
  - External callers of `openConsole(for:)` / `openConsole(forSavedProcess:)` update both `selectedConsoleTarget` and `selectedConsoleItems` so deep-linking from the Menu Bar highlights the right row in the Desktop App.
- **Alternative considered**: Replacing `ConsoleTarget` everywhere. Rejected because `ProcessLogService` and existing tests depend on `ConsoleTarget`; keeping `ConsoleSidebarItem` as the UI selection layer avoids churning log-streaming internals.

### 2. Saved Projects in `ProcessConsoleWindowView` Sidebar
- **Decision**: Add a `savedProjectProjections` (or `consoleSavedProjects`) projection on `RuntimeStore` honoring `consoleSearchQuery` (matching project name, process name, command, working directory, or port) and `effectiveExpansion(for: projection.groupID, kind: .project, ...)`.
- Render the **Saved Projects** section above live groups in `ProcessConsoleWindowView`'s sidebar `List`. Each project header shows name, `runningCount/totalCount` badge, `Start All` / `Stop All` hover/inline controls, and a right-click context menu (`Start All`, `Stop All`, `Edit...`, `Export mprocs.yaml...`, `Delete Project`).
- When a single stopped `.savedProcess` is selected, the detail pane shows a dedicated stopped-process view with command, working directory, optional port, `Start` button, and any retained supervised log buffer.

### 3. In-App Drag & Drop (`ConsoleDragPayload`)
- **Decision**: Define `ConsoleDragPayload: Codable, Transferable, Sendable` (using a custom `UTType` or `.json` representation) containing `[ConsoleSidebarItem]`.
- When dragging a row that is currently part of `selectedConsoleItems`, package all `selectedConsoleItems`; otherwise package just the dragged item.
- Drop targets:
  - **Saved Project header / section**: Accepts `.hostProcess` items (converted via `RuntimeStore.processDefinition(from:)` and added deduplicated via `addProcess(_:toProjectID:)`) and `.savedProcess` items from *other* projects (moved atomically via `moveSavedProcesses(_:toProjectID:)`).
  - **Saved Process row**: Accepts `.savedProcess` items from the *same* project to reorder via `reorderSavedProcess(id:inProjectID:beforeProcessID:)` (or from another project to move + insert at that position).
- **Alternative considered**: `NSItemProvider` string-encoded IDs. Rejected in favor of SwiftUI `Transferable` + `Codable`, which is type-safe and supports multi-item payloads cleanly.

### 4. Persistent Ignore/Hide (`IgnoredProcessRule`)
- **Decision**: Add `IgnoredProcessRule: Codable, Equatable, Hashable, Identifiable, Sendable` to `ProcessConsoleModels.swift` and `ignoredProcessRules: [IgnoredProcessRule] = []` to `AppPreferences` (decoded with `decodeIfPresent ?? []` for backwards compatibility).
- **Rule identity** (since PIDs are ephemeral across restarts):
  - `.hostProcess(processName: String, commandLine: String?, workingDirectory: String?)` — normalized via `PortHistoryItem.normalizeCommand` and `PortHistoryItem.normalizeWorkingDirectory` (with `executablePath` fallback when `commandLine` is nil).
  - `.container(projectName: String, serviceName: String)` — matches Docker Compose container items by `(projectName, serviceName)`.
- **Filtering & Un-ignore**:
  - `consoleRuntimeLayout` filters out matching processes/containers unless `showIgnoredConsoleItems` is `true` on `RuntimeStore`.
  - When `showIgnoredConsoleItems` is `true`, ignored items render with an `Ignored` badge and an `Un-ignore` context menu option.
  - `SettingsView` adds an **Ignored** tab (or section) listing `preferences.ignoredProcessRules` with per-rule remove and "Clear All" buttons.
- **Alternative considered**: Ignoring by PID or port number. Rejected because PIDs change every run and ports can be reused by unrelated tools.

### 5. Keyboard `Delete` & Context Menu Multi-Selection Semantics
- **Decision**: Attach `.onDeleteCommand` to the sidebar `List` (and explicit actions in context menus and the multi-selection bulk view):
  - Selected `.savedProcess` items -> `removeSavedProcesses(_:)` (removes from their parent `SavedProject`, does not kill running OS processes).
  - Selected `.hostProcess` / `.container` items -> `ignoreConsoleItems(_:)` (creates deduplicated `IgnoredProcessRule` entries without terminating processes).
- Context menu helper `effectiveContextItems(for clickedItem: ConsoleSidebarItem) -> Set<ConsoleSidebarItem>`: if `selectedConsoleItems.contains(clickedItem)`, act on `selectedConsoleItems`; otherwise act on `[clickedItem]`.

## Risks / Trade-offs

- **SwiftUI `List(selection:)` with `Section` headers and `.dropDestination`**: On macOS, `List` section headers can sometimes intercept or narrow drop hit-testing. -> Mitigation: attach `.dropDestination` to both the project header view and the project's child row container, and provide clear visual drop-target highlighting.
- **Overly broad ignore rules**: If a generic process name like `node` has neither `commandLine` nor `workingDirectory`, ignoring it by name alone could hide other `node` processes. -> Mitigation: prefer exact `(processName, workingDirectory, commandLine)` matching whenever available, and only fall back to `processName` when both `workingDirectory` and `commandLine` are empty; surface `Show Ignored` count in the toolbar so users notice hidden items.
- **Selection staleness on polling refresh**: Live PIDs disappear when processes exit. -> Mitigation: prune `.hostProcess` / `.container` entries from `selectedConsoleItems` only when no longer present in the latest snapshot (while keeping `.savedProcess` selections stable).
