# Design

## Context

See [proposal.md](proposal.md) for motivation and [specs/](specs/) for behavioral requirements. Today:
- `MenuBarPopoverView.swift` and `ProcessConsoleWindowView.swift` render interactive rows, group/project headers, and borderless/bordered controls with no hover cursors or hover highlights.
- `MenuBarPopoverView.swift` has no `.contextMenu` modifiers on any row, and `ProcessConsoleWindowView.swift` exposes `"Edit..."` only on Saved Project headers (`savedProjectContextMenu`) and `"Edit Project..."` on the stopped Saved Process detail header — there is no direct `"Edit Process..."` shortcut for individual Saved Processes.
- `openspec/specs/desktop-project-management/spec.md` previously restricted the Menu Bar Popover from exposing editing menus or editor sheets; per user direction, Popover right-click `Edit Project...` / `Edit Process...` shortcuts will activate the Console window and open the editor sheet there without presenting an editor sheet inside the popover.
- `RuntimeStore` tracks `busyStackIDs`, `busyPortIDs`, `busySavedProjectIDs`, `busySavedProcessIDs`, and `busyHistoryIDs` as untyped ID sets without distinguishing starting vs. stopping phases, `startProject`/`stopProject` do not mark individual processes, `refreshing` is `@ObservationIgnored`, and `ProcessLogService` / `RuntimeStore` do not expose an explicit log stream attachment loading state.
- `RuntimeStatus` shows only binary running/stopped symbols (`play.circle.fill` / `stop.circle`), and process/container rows across both surfaces share generic SF Symbols (`terminal.fill`, `shippingbox.fill`, `square.stack.3d.up.fill`).
- DevBar builds via SwiftPM (`Package.swift`, macOS 14 deployment target) and `scripts/bundle-app.sh` (which only copies `Resources/Info.plist`), frequently under Xcode Command Line Tools without Xcode asset catalog compilation.

## Goals / Non-Goals

**Goals:**
- Provide balanced pointing-hand cursors and subtle semantic hover highlights across interactive rows, headers, and controls in `MenuBarPopoverView` and `ProcessConsoleWindowView` without cursor leaks or layout shifts.
- Add right-click context menus to all Popover row types and support direct `"Edit Process..."` (single-process mode with one-click expansion to full project) and `"Edit Project..."` across both surfaces, hosted inside `ProcessConsoleWindowView`'s sheet.
- Surface explicit animated `Starting...`, `Stopping...`, and `Updating...` transition states, an animated polling/manual refresh indicator, and `"Attaching to log stream..."` loading feedback while respecting macOS Reduce Motion.
- Implement a pure-Swift `ProcessIconResolver` in `DevBarCore` and crisp SwiftUI vector/monogram + SF Symbol `ProcessIconView` in `DevBarApp` for runtimes, package managers, dev tools, proxies, and databases with clean fallbacks and full unit test coverage.

**Non-Goals:**
- Presenting `SavedProjectEditorView` or `NSOpenPanel` inside `MenuBarExtra(.window)` (auto-dismiss risk when focus shifts).
- Adding bundled `.xcassets`, PNG, or SVG asset pipelines to `Package.swift` / `scripts/bundle-app.sh`.
- Changing log buffer retention, filtering semantics, or `AppPreferences` JSON schema.

## Decisions

### 1. Counter-Backed Pointing-Hand Cursor & Row Hover Highlights (`RuntimeComponents.swift`)
- **Decision**: Implement reusable view modifiers in `Sources/DevBarApp/Views/RuntimeComponents.swift`:
  - `pointingHandOnHover(_ enabled: Bool = true)` backed by a `@MainActor` active-hover reference counter (`HoverCursorCoordinator`) and per-view `@State private var isHovered = false`. Entering increments the counter and sets `NSCursor.pointingHand`; exiting, disabling, or `.onDisappear` decrements the counter (clamped to `>= 0`) and restores `NSCursor.arrow` when the count reaches zero.
  - `runtimeHoverHighlight(cornerRadius: CGFloat = 6, isEnabled: Bool = true, isSelected: Bool = false)` applying a subtle semantic fill (`Color.primary.opacity(isHovered && !isSelected ? 0.06 : 0)`) with a short opacity transition guarded by `@Environment(\.accessibilityReduceMotion)`.
- **Rationale**: Naive `NSCursor.pointingHand.push()` / `pop()` in SwiftUI `.onHover` leaks cursors when `MenuBarExtra` closes mid-hover or when nested buttons inside hovered rows exit out of order. A reference-counted `set()` coordinator handles nested hover regions (`row -> button`) and `.onDisappear` cleanup deterministically on macOS 14+ without requiring macOS 15's `.pointerStyle(.link)`.
- **Alternative considered**: AppKit `NSViewRepresentable` `addCursorRect` overlay. Rejected because SwiftUI `List(selection:)` row reuse and `MenuBarExtra` popover resizing can defer cursor rect invalidation.

### 2. Cross-Surface Popover Context Menus & Single-Process Editor Mode (`SavedProjectModels.swift`, `SavedProjectEditorView.swift`, `RuntimeStore.swift`, `MenuBarPopoverView.swift`, `ProcessConsoleWindowView.swift`)
- **Decision**:
  - Add `.contextMenu` to Popover Saved Project headers, Saved Process rows, active/history port rows, and Docker Compose stack rows using the same action semantics as inline buttons plus workspace launchers (`Reveal in Finder`, `Open in Editor`, `Open in Terminal`), `Remove from History` (stopped history rows), and `Edit Project...` / `Edit Process...` (saved items). Also make Popover Saved Project headers clickable across their label region to toggle expansion.
  - Extend `SavedProjectEditorDraft` with `editingProcessID: UUID? = nil` and `isSingleProcessMode: Bool = false`. Keep `processes` holding all project processes so switching from single-process edit (`"Edit Full Project..."` action in the sheet) to full project editing is a seamless state toggle preserving unsaved edits. In single-process mode, `SavedProjectEditorView` displays the owning project name as context, renders and validates only the targeted `SavedProjectProcessDraft`, and updates only that element in `SavedProject.processes` on save.
  - Add `RuntimeStore.openEditProject(id:activateConsole:)` and `RuntimeStore.openEditSavedProcess(projectID:processID:activateConsole:)`. When invoked from `MenuBarPopoverView`, they populate `activeSavedProjectDraft` and call `openConsoleWindow()` so `ProcessConsoleWindowView` hosts the sheet.
  - Rename `"Edit..."` to `"Edit Project..."` in `ProcessConsoleWindowView.savedProjectContextMenu`, add `"Edit Process..."` and `"Edit Project..."` to single-item `savedProcessContextMenu`, and add `"Edit Process..."` to `stoppedSavedProcessDetailView`.
- **Rationale**: Keeps `MenuBarPopoverView` as a fast launcher without cramped sheets or `NSOpenPanel` focus-dismissal bugs, while honoring single-process editing ergonomics cleanly without duplicating editor forms.
- **Alternative considered**: Creating a separate `SavedProcessEditorView` sheet struct and second `.sheet` modifier on `ProcessConsoleWindowView`. Rejected to avoid duplicating validation, directory picker, and keyboard shortcut logic.

### 3. Explicit Transition Phases, Observable Refresh State, and Log Stream Attachment State (`RuntimeStore.swift`, `ProcessLogService.swift`, `RuntimeStatus.swift`)
- **Decision**:
  - Introduce `RuntimeTransitionPhase: String, Equatable, Hashable, Sendable { case starting, stopping, updating }` in `DevBarCore`.
  - On `RuntimeStore`, keep existing `busy*` sets intact for backwards compatibility while adding typed transition maps:
    - `savedProcessTransitions: [UUID: RuntimeTransitionPhase]` (populated by `startSavedProcess`, `stopSavedProcess`, `restartSavedProcess`—switching `.stopping` to `.starting`—and batch `startProject`, `stopProject`, `startSavedProcesses`, `stopSavedProcesses`).
    - `savedProjectTransitions: [UUID: RuntimeTransitionPhase]`, `historyTransitions: [String: RuntimeTransitionPhase]`, and `hostPIDTransitions: [Int32: RuntimeTransitionPhase]` (for host terminate/relaunch).
  - Resolve effective display state for rows from explicit transitions first, then `SupervisedProcess.state` (`.starting` / `.stopping`), then running/stopped status so `.stopping` rows never flash `"Stopped"` mid-termination.
  - Expose `public private(set) var isRefreshing: Bool = false` on `RuntimeStore` driven by the `refreshNow()` loop (updating both `MenuBarPopoverView` and `ConsoleSidebarView` refresh buttons via a shared `AnimatedRefreshIcon` that rotates smoothly while active and settles cleanly to a 360° multiple without reverse-spinning, or pulses softly under Reduce Motion).
  - Expose `public var isAttaching: Bool` on `ProcessLogSessionSnapshot` and `public private(set) var isAttachingLogStream: Bool` on `RuntimeStore`:
    - Set `isAttachingLogStream = true` immediately in `syncLogTargetsIfNeeded` when selecting live targets with no retained replay.
    - In `ProcessLogService.selectTargets`, set `isAttaching = hasLiveTargets && retainedEntries.isEmpty`, clearing it on first received entry, first status message, completion of host stream setup + unified backfill (`fetchRecentEntries`), or a bounded ~500ms attach timer for Docker streams so silent containers never spin indefinitely.
  - Upgrade `RuntimeStatus` (`RuntimeStatus.swift`) to accept `RuntimeDisplayState` (`.running`, `.stopped`, `.starting`, `.stopping`, `.updating`) and render a pulsing symbol + optional compact transition label (`Starting...`, `Stopping...`, `Updating...`) honoring `accessibilityReduceMotion`.
- **Rationale**: Surfaces all three async wait phases accurately across both UI surfaces without changing `ProcessSupervisor` or log buffering internals.
- **Alternative considered**: Using macOS 15's `.symbolEffect(.rotate)` and guessing transition directions in views. Rejected because Package.swift targets `.macOS(.v14)` and views cannot distinguish `Start` vs `Stop` from a boolean `busySavedProcessIDs` membership alone.

### 4. Pure-Swift Process Icon Resolver & Vector/Monogram Badges (`ProcessIconResolver.swift`, `RuntimeComponents.swift`)
- **Decision**:
  - Create `ProcessIconKind` and `ProcessIconResolver` in `Sources/DevBarCore/Runtime/ProcessIconResolver.swift`.
  - Resolution inputs: `command: String?`, `processName: String?`, `executablePath: String?`, `composeServiceName: String?`, `isDocker: Bool`.
  - Resolution order:
    1. Strip leading `KEY=VALUE` assignments and shell/env wrappers (`env`, `exec`, `command`, `nohup`, `sh -c`, `zsh -lc`, `bash -c`, `sudo`) to inspect the primary executable token and subcommand/script arguments (e.g., `node .../vite` -> `.vite`, `npx next` -> `.nextjs`, `python -m uvicorn` -> `.python`, `pnpm run dev` -> `.pnpm`).
    2. Inspect container `composeServiceName` / `processName` when container-backed or when wrapper script paths (e.g. `./start-minio.sh`) don't name the binary in token 0.
    3. Match runtimes (`node`, `bun`, `deno`, `python`, `go`, `java`, `rust`, `ruby`, `php`, `dotnet`, `elixir`), package managers (`npm`, `pnpm`, `yarn`), web/build tools (`vite`, `nextjs`, `webpack`, `esbuild`), databases/storage (`postgres`, `mysql`, `mongodb`, `redis`, `clickhouse`, `minio`), and infra (`docker`, `nginx`, `caddy`, `traefik`, `tunnel`, `kubernetes`).
    4. Fall back to `.app` when `executablePath` points inside a `.app/` bundle (excluding embedded runtime frameworks like `Python.framework/`), `.docker` when `isDocker` is true, or `.terminal` otherwise.
  - Implement `ProcessIconView` in `Sources/DevBarApp/Views/RuntimeComponents.swift` rendering compact 14–20pt custom SwiftUI vector/monogram glyphs and SF Symbols with semantic Light/Dark palette contrast, grayscale distinguishability, and descriptive accessibility labels.
- **Rationale**: Keeps icon classification deterministic and unit-testable in `DevBarCoreTests`, avoids asset bundle packaging friction with Command Line Tools and `scripts/bundle-app.sh`, and guarantees crisp vector scaling.
- **Alternative considered**: Bundled PNG/SVG assets in `Resources/`. Rejected per user preference and SwiftPM/CLT build simplicity.

## Risks / Trade-offs

- **Nested hover areas inside `List(selection:)` or `ScrollView`** → Mitigation: Use the reference-counted `HoverCursorCoordinator` with `.onDisappear` cleanup so moving between nested controls and rows never drops the pointing-hand cursor prematurely or leaves it stuck after dismissal.
- **Brief background poll flashes on the refresh icon** → Mitigation: Drive continuous rotation strictly from `store.isRefreshing` and ease to the next full 360° stop rather than snapping back to 0°; keep manual/background transitions smooth and subtle.
- **Silent Docker container logs leaving attachment spinner visible** → Mitigation: Clear `ProcessLogService`'s `isAttaching` flag on first log chunk, first error/exit status, or a short (~500ms) post-spawn timer if the container stream stays open silently.
- **Brand icon recognition at 14–16pt** → Mitigation: Pair distinct silhouette/shape cues with 1–2 character monogram badges or SF Symbols so every icon stays crisp at small menu-bar row sizes and remains identifiable in grayscale / Increase Contrast mode.

## Migration Plan

All additions are additive to `DevBarCore` models/store and `DevBarApp` views; `AppPreferences` persistence format is unchanged, so no data migration or rollback steps are needed.
