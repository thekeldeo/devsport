# Tasks

## 1. Process Icon Classification (`DevBarCore`)

- [x] 1.1 Add `ProcessIconKind` and `ProcessIconResolver` in `Sources/DevBarCore/Runtime/ProcessIconResolver.swift` to classify commands, executables, process names, and container service names across runtimes (`node`, `bun`, `deno`, `python`, `go`, `java`, `rust`/`cargo`, `ruby`, `php`, `dotnet`, `elixir`), package managers (`npm`, `pnpm`, `yarn`), build/web tools (`vite`, `nextjs`, `webpack`, `esbuild`), databases/storage (`postgres`, `mysql`/`mariadb`, `mongodb`, `redis`/`valkey`, `clickhouse`, `minio`), and infrastructure (`docker`, `nginx`, `caddy`, `traefik`, `tunnel`, `kubernetes`) with `.app`, `.docker`, and `.terminal` fallbacks; verify `swift build` compiles `DevBarCore`.
- [x] 1.2 Create `Tests/DevBarCoreTests/ProcessIconResolverTests.swift` covering leading `KEY=VALUE` / shell wrappers, versioned binaries (`python3.12`, `postgres16`, `node22`), package managers vs. `node_modules/.bin` tool invocations, Docker container service names, `.app` bundle executables, and fallback classifications; verify `./scripts/run-tests.sh --filter ProcessIconResolverTests` passes.

## 2. Transition, Polling & Log-Attachment State (`DevBarCore`)

- [x] 2.1 Add `RuntimeTransitionPhase` (`starting`, `stopping`, `updating`) in `Sources/DevBarCore/Models/SavedProjectModels.swift`, extend `SavedProjectEditorDraft` with `editingProcessID: UUID?` and `isSingleProcessMode: Bool`, and verify `swift build` compiles without breaking existing `SavedProjectEditorDraft` callers.
- [x] 2.2 Update `Sources/DevBarCore/Store/RuntimeStore.swift` to track typed transition maps (`savedProcessTransitions`, `savedProjectTransitions`, `historyTransitions`, `hostPIDTransitions`) across individual and batch start/stop/restart/terminate flows, expose observable `isRefreshing` and `isAttachingLogStream`, and add `openEditProject(id:activateConsole:)` and `openEditSavedProcess(projectID:processID:activateConsole:)`; add unit tests in `Tests/DevBarCoreTests/` covering single-process draft setup, start/stop/restart transition tracking, and `isRefreshing` / `isAttachingLogStream` lifecycle, and verify `./scripts/run-tests.sh --filter RuntimeStore` passes.
- [x] 2.3 Update `ProcessLogSessionSnapshot` and `ProcessLogService` (`Sources/DevBarCore/Logging/ProcessLogService.swift`) to expose `isAttaching` (`true` while attaching live streams without retained replay; cleared on first received entry, first status message, completion of host backfill, or a bounded initial attach timeout for silent container streams), and add unit tests in `Tests/DevBarCoreTests/ProcessLogServiceTests.swift` verifying `isAttaching` transitions; verify `./scripts/run-tests.sh --filter ProcessLogServiceTests` passes.

## 3. Shared Hover, Status, Icon & Animation Components (`DevBarApp`)

- [x] 3.1 Add `HoverCursorCoordinator`, `pointingHandOnHover(_:)`, `runtimeHoverHighlight(...)`, `AnimatedRefreshIcon`, and `ProcessIconView` (pure SwiftUI vector/monogram shapes and SF Symbol fallbacks honoring `accessibilityReduceMotion` and Light/Dark/grayscale contrast) in `Sources/DevBarApp/Views/RuntimeComponents.swift`; verify `swift build` succeeds.
- [x] 3.2 Extend `RuntimeStatus` in `Sources/DevBarApp/Views/RuntimeStatus.swift` to accept transitional states (`running`, `stopped`, `starting`, `stopping`, `updating`) with pulsing animation, accessible labels, and compact transition cues while retaining `RuntimeStatus(isRunning:)` compatibility; verify `swift build` succeeds.

## 4. Editing Flow, Context Menus & Surface Polish (`DevBarApp`)

- [x] 4.1 Update `Sources/DevBarApp/Views/SavedProjectEditorView.swift` to support single-process editing mode when `isSingleProcessMode` is true (displaying owning project context, validating and saving only the targeted process in `SavedProject.processes`, and providing an `"Edit Full Project..."` switch that preserves unsaved edits); verify `swift build` and `./scripts/run-tests.sh --filter RuntimeStoreSavedProjectsTests` pass.
- [x] 4.2 Update `Sources/DevBarApp/Views/MenuBarPopoverView.swift` to integrate `ProcessIconView`, `runtimeHoverHighlight` and `pointingHandOnHover` on rows, clickable project header toggle, and controls, right-click `.contextMenu` on Saved Project headers, Saved Process rows, active/history port rows, and Compose stack rows (delegating `Edit Project...` and `Edit Process...` to `ProcessConsoleWindowView` without inline sheets), pulsing `Starting...`/`Stopping...`/`Updating...` indicators, and `AnimatedRefreshIcon` on the Refresh button; verify `swift build` succeeds.
- [x] 4.3 Update `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift` to integrate `ProcessIconView` in sidebar rows and detail headers, `runtimeHoverHighlight` and `pointingHandOnHover` on sidebar headers/rows/toolbar/detail controls, rename project context menu `"Edit..."` to `"Edit Project..."`, add `"Edit Process..."` and `"Edit Project..."` to single Saved Process context menus and `stoppedSavedProcessDetailView`, render pulsing `Starting...`/`Stopping...` transitions, wire `AnimatedRefreshIcon` on the sidebar refresh button, and display an animated `"Attaching to log stream..."` loading state in `ConsoleLogStreamView` while `store.isAttachingLogStream` is active; verify `swift build` succeeds.

## 5. Integration & UI Verification

- [x] 5.1 Run `./scripts/run-tests.sh` and `./scripts/bundle-app.sh` and verify the full unit test suite and `.app` bundle build complete with zero errors.
- [ ] 5.2 Inspect `build/DevBar.app` in Light Mode, Dark Mode, and Reduce Motion: verify hover highlights and balanced pointing-hand cursors (including closing the Popover while hovering), Popover and Console right-click menus (`Edit Process...` single-process editing and `"Edit Full Project..."`), animated `Starting...`/`Stopping...`/`Updating...` states, animated Refresh indicator, `"Attaching to log stream..."` loading feedback, and recognizable icons across runtimes, package managers, tools, databases, and fallbacks.

## 6. Verification Follow-ups

- [x] 6.1 Expose project export and deletion in the single Saved Process context menu and stopped Saved Process detail header, using the existing project actions and distinguishing project deletion from process removal.
- [x] 6.2 Show the animated Updating status for busy or transitioning Compose stacks in the Console, including groups rendered as a flat container row, using the existing stack state and shared transition indicator.
