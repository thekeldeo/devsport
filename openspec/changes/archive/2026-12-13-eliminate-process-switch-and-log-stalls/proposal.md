# Proposal

## Why

Switching between processes in multi-service Saved Projects (such as a 7-process `acads` workspace running `./run-local.sh ...` scripts with active listening ports and continuous log traffic) still exhibits multi-second UI delays. Empirical profiling on this machine shows that `@MainActor` is saturated by two compounding bottlenecks: `consoleRuntimeLayout` blocks the main thread for ~689 ms (Release) / ~1,113 ms (Debug) on every 2-second poll cycle due to repeated $O(N)$ process-tree scans inside a nested loop, while unmemoized `consoleSavedProjects` and detail views re-evaluate every 100 ms (~49 ms Release / ~80 ms Debug) whenever any supervised process emits a log line, compounded by tearing down the native `PagedLogView` on each switch, redundant actor/syscall work during target switching, and uncapped structured-log badge scanning.

## What Changes

- **Eliminate quadratic/cubic main-thread layout and sidebar stalls (`RuntimeStore`)**:
  - Build a per-snapshot parent-to-children PID index so supervised process tree lookups run in $O(\text{subtree})$ instead of repeated full scans of `allProcesses`.
  - Compute `savedProjectOwnedPIDs()` once per `consoleRuntimeLayout` pass and pass it into `scopedConsoleProcesses()` / `consoleTab(for:...)` instead of recomputing it for every visible host process.
  - Memoize `consoleSavedProjects` on `consoleSidebarVersion` and drive sidebar and detail lifecycle status (`consoleSavedProjects`, `displayState(forHostProcess:)`) from `sidebarSupervisors` (lifecycle-only snapshots without `LogRingBuffer`) so 100 ms log bursts do not invalidate `ConsoleSidebarView` or `ProcessConsoleWindowView.detailView`.
  - Eliminate synchronous `portProbe.inspectProcess(pid:)` calls inside `relaunchCandidateForSelectedProcess` on `@MainActor` by reading cached `rawProcessSnapshotByPID`.
  - Guard filter and expansion `didSet` handlers against no-op mutations so switching processes does not trigger redundant projections.
- **Make target switching immediate and glitch-free (`ProcessLogService`, `ProcessSupervisor`, `ProcessConsoleWindowView`)**:
  - Keep `LogViewport` (`PagedLogView`) mounted across target switches and empty states (overlaying `emptyLogStateView` instead of destroying and recreating the `NSScrollView` and pooled `NativeLogCell` instances).
  - Seed supervised target logs immediately during `selectTargets` without an unnecessary empty-snapshot flash or redundant `supervisor.allSupervisedProcesses()` round-trip when the target is already matched, and avoid blocking supervised switches behind `inspectOpenFiles` or slow Unified Log backfill.
  - For unsupervised host processes that require Unified Log streaming, keep target attach non-blocking by publishing inspection/TTY state and starting live streaming without stalling UI responsiveness behind `log show --last 2m`.
  - Decouple `ProcessSupervisor` 100 ms full-buffer snapshots from the console streaming path so full `LogRingBuffer` copies are not pushed to `@MainActor` unless the popover log drawer is actively observing a process, and avoid double `Array(pages)` materialization in `ProcessLogService.notifySupervisedProcesses`.
- **Bound structured-log badge scanning and coalesce layout refreshes (`LogStructuredContentParser`, `PagedLogView`)**:
  - Tighten `mightContainStructuredContent` so ordinary bracketed log prefixes (timestamps, tags like `[nodemon]` or `[13/Dec/2026:...]`) do not wake `LogDecorations`.
  - Avoid redundant SQL scans when JSON is already matched at the start of a line, cap candidate scanning length/attempts so non-JSON JS object dumps cannot degrade into $O(N^2)$ work, and coalesce asynchronous badge refreshes in `PagedLogView`.
- **Default release configuration in app bundling (`scripts/bundle-app.sh`)**:
  - Default `scripts/bundle-app.sh` to `release` (while keeping an explicit `debug` argument override) so bundled `build/DevBar.app` builds run with compiler optimizations.

## Capabilities

### New Capabilities
- None.

### Modified Capabilities
- `console-responsiveness`: Add responsiveness guarantees for process switching and sidebar/detail isolation under concurrent multi-process Saved Project logging, eliminating multi-hundred-millisecond main-thread layout stalls and preserving the mounted log viewport across switches.
- `process-log-streaming`: Require immediate supervised log seeding without intermediate empty-state teardown or blocking descriptor/Unified Log stalls, and non-blocking Unified Log backfill for external host processes.
- `enhanced-log-viewer`: Require bounded structured-content badge detection that ignores common non-JSON bracketed log prefixes and caps pathological non-JSON scanning while preserving valid inline JSON/SQL detection.

## Impact

- **Core Store & Runtime**: `Sources/DevBarCore/Store/RuntimeStore.swift`, `Sources/DevBarCore/Runtime/ProcessSupervisor.swift`
- **Logging Pipeline**: `Sources/DevBarCore/Logging/ProcessLogService.swift`, `Sources/DevBarCore/Logging/LogStructuredContentParser.swift`
- **Desktop Console UI**: `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift`, `Sources/DevBarApp/Views/PagedLogView.swift`, `Sources/DevBarApp/Views/NativeLogCell.swift`
- **Build Tooling**: `scripts/bundle-app.sh`
- **Tests**: Unit and performance regression tests in `Tests/DevBarCoreTests/` covering PID-tree indexing, sidebar memoization & log-tick isolation, immediate supervised switch seeding, non-blocking external attach, and bounded JSON/SQL badge scanning.
