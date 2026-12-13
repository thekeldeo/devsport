# Tasks

## 1. Core Models & Preferences

- [x] 1.1 Add `ConsoleSidebarItem` and `IgnoredProcessRule` (with normalized host-process and container matching helpers) to `Sources/DevBarCore/Models/ProcessConsoleModels.swift`, plus `ConsoleDragPayload` (`Codable`, `Transferable`, `Sendable`) for in-app drag-and-drop; verify `swift build` succeeds.
- [x] 1.2 Add `ignoredProcessRules: [IgnoredProcessRule] = []` to `AppPreferences` in `Sources/DevBarCore/Models/DomainModels.swift` with backwards-compatible `decodeIfPresent ?? []` decoding; add unit tests in `Tests/DevBarCoreTests/` verifying legacy JSON decoding and `IgnoredProcessRule` matching, and verify with `swift test`.

## 2. RuntimeStore State, Project Organization & Ignore Filtering

- [x] 2.1 Add `selectedConsoleItems: Set<ConsoleSidebarItem> = []` and `showIgnoredConsoleItems: Bool = false` to `Sources/DevBarCore/Store/RuntimeStore.swift`, keeping `selectedConsoleTarget` synchronized for single-item selection and external `openConsole(...)` deep-links.
- [x] 2.2 Add `RuntimeStore` Saved Project organization methods: `consoleSavedProjects` (filtered by `consoleSearchQuery`), `createSavedProject(fromHostProcesses:)`, `addHostProcesses(_:toProjectID:)`, `moveSavedProcesses(_:toProjectID:)`, `reorderSavedProcess(id:inProjectID:beforeProcessID:)`, and `removeSavedProcesses(_:)`.
- [x] 2.3 Add `RuntimeStore` ignore/un-ignore methods (`ignoreConsoleItems(_:)`, `unignoreRule(id:)`, `clearAllIgnoredRules()`, `isIgnored(_:)`) and filter ignored host processes and containers out of `consoleRuntimeLayout` when `showIgnoredConsoleItems` is `false`.
- [x] 2.4 Add unit tests in `Tests/DevBarCoreTests/` covering `moveSavedProcesses`, `reorderSavedProcess`, `removeSavedProcesses`, `addHostProcesses` deduplication, `ignoreConsoleItems`, and `consoleRuntimeLayout` filtering; verify with `swift test`.

## 3. Menu Bar Quick-Launcher Simplification

- [x] 3.1 Update `Sources/DevBarApp/Views/MenuBarPopoverView.swift` to remove the `+ Project` menu, `.sheet(item: $store.activeSavedProjectDraft)`, per-project `...` menu (`Edit...`, `Export mprocs.yaml...`, `Delete`), per-history-row `+` project menu, and `importMprocsYAML`/`exportMprocsYAML` helpers while keeping Saved Project `Start All` / `Stop All` / `Start` / `Stop` / `Logs` controls intact; verify `swift build` succeeds.

## 4. Desktop App Sidebar, Multi-Select, Drag & Drop, and Context Menus

- [x] 4.1 Update `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift` to add the `+ Project` menu (`New Project...`, `Import mprocs.yaml...`), `Show Ignored` toggle/count badge, and `.sheet(item: $store.activeSavedProjectDraft)` hosting `SavedProjectEditorView`.
- [x] 4.2 Add the **Saved Projects** section above live groups in `ProcessConsoleWindowView` (showing running and stopped saved processes, `Start All` / `Stop All` header controls, and a stopped-process detail view when a single stopped saved process is selected).
- [x] 4.3 Upgrade the sidebar `List` to `selection: $store.selectedConsoleItems` (`Set<ConsoleSidebarItem>`), add the Multi-Selection Bulk Actions detail view when 2+ items are selected, and wire `.onDeleteCommand` to remove saved processes and ignore live processes/containers without terminating them.
- [x] 4.4 Add `.draggable` / `.dropDestination` (`ConsoleDragPayload`) for adding live processes to Saved Projects, moving saved processes between projects, and reordering saved processes within a project, plus right-click `.contextMenu` on Saved Project headers, saved process rows, and live process/container rows (honoring multi-selection).
- [x] 4.5 Add an Ignored Processes section/tab in `Sources/DevBarApp/Views/SettingsView.swift` to inspect, remove individual rules, or clear all `ignoredProcessRules`; verify `swift build` succeeds.

## 5. End-to-End Verification

- [x] 5.1 Run `./scripts/run-tests.sh` (or `swift test`) and `./scripts/bundle-app.sh` to confirm all unit tests pass and `DevBar.app` builds cleanly.
