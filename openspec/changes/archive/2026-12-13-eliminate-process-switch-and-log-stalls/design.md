# Design

## Context

See `proposal.md` for empirical profiling numbers and motivation.

DevBar's desktop console runs on `@MainActor` via SwiftUI `@Observable` (`RuntimeStore`) backed by `ProcessSupervisor`, `ProcessLogService`, and an AppKit `PagedLogView` (`NSScrollView` + pooled `NativeLogCell` views).

Current constraints shaping the design:
- Existing tests and benchmarks (`ProcessLogServiceTests`, `RuntimeStoreSavedProjectsTests`, `ConsoleBenchmark`, `ConsoleReplay`) verify `store.supervisedProcesses` log buffer contents, `isAttaching` transitions for Docker and Unified Log host targets, and `HeldProbe` open-file inspection behavior.
- Saved Projects such as `acads` frequently define multiple shell-script processes (`./run-local.sh <service>`) with `port == nil` that spawn child `node`/`nodemon`/`vite`/`webpack` processes binding multiple TCP ports.
- `RuntimeStore` maintains both `allProcesses` (~500–800 macOS processes) and `rawProcessSnapshotByPID`, updated every 2 seconds while the console is open, plus `supervisedProcesses` updated every 100 ms during active output.

## Goals / Non-Goals

**Goals:**
- Reduce `consoleRuntimeLayout` main-thread cost for a 7-process running Saved Project from ~689 ms (Release) / ~1,113 ms (Debug) to < 5 ms.
- Reduce `consoleSavedProjects` main-thread cost to < 1 ms on cache hit and 0 ms on 100 ms supervisor log-output ticks (zero sidebar/detail SwiftUI invalidations during pure log traffic).
- Eliminate `PagedLogView` teardown/recreation and empty-state flashing when switching between supervised processes with buffered logs.
- Remove synchronous `portProbe.inspectProcess` syscalls from SwiftUI view body evaluation (`relaunchCandidateForSelectedProcess`).
- Bound `LogStructuredContentParser` badge detection work on high-noise and large non-JSON log lines, and coalesce asynchronous badge refreshes in `PagedLogView`.
- Default `scripts/bundle-app.sh` to optimized `release` builds.

**Non-Goals:**
- Changing the `ProcessSupervisor` 100 ms `outputPublication` contract relied on by `LogDrawerView` and `ConsoleBenchmark`/`ConsoleReplay`.
- Changing macOS Unified Log semantics for external non-Node processes where `ProcessLogServiceTests` expects `isAttaching` to clear when historical backfill completes.
- Rewriting `PagedLogView` or replacing SwiftUI `List` in the console sidebar.

## Decisions

### 1. Lazily cached `ProcessTopologyIndex` and single-pass `savedProjectOwnedPIDs()`
- **Decision**: Maintain an `@ObservationIgnored` cached topology index inside `RuntimeStore`, keyed by a monotonically increasing `processGraphVersion` bumped whenever `allProcesses`, `hostPorts`, or `rawProcessSnapshotByPID` mutate. The index stores:
  - `childrenByPPID: [Int32: [Int32]]` (built in one $O(N)$ pass across `allProcesses`, `hostPorts`, and `rawProcessSnapshotByPID`)
  - `pidsByPGID: [Int32: [Int32]]`
  - `processByPID: [Int32: SystemProcess]`
- **Usage**:
  - `supervisedTreePIDs(for:)` performs a BFS over `pidsByPGID` and `childrenByPPID` in $O(\text{subtree})$ instead of repeated $O(N)$ `while changed` loops over `allProcesses` and `hostPorts`.
  - `matchingLivePorts(for:)` computes `activeSup`'s `treePIDs` **once** before iterating `allCombinedPorts` instead of recomputing it for every port.
  - `consoleRuntimeLayout` computes `let ownedPIDs = savedProjectOwnedPIDs()` **once** and passes it into `scopedConsoleProcesses(ownedPIDs:)` and `consoleTab(for:hostPortsByPID:ownedPIDs:)`, eliminating the $V + 1$ redundant invocations of `savedProjectOwnedPIDs()` per refresh.
  - Inside `savedProjectOwnedPIDs()`, the final descendant expansion uses a BFS over `childrenByPPID` instead of a `while changed` full scan of `allProcesses` and `rawProcessSnapshotByPID`.
- **Alternatives considered**: Moving `consoleRuntimeLayout` to a background actor. Rejected because fixing the $O(V \times S \times P \times N)$ algorithm makes the synchronous pass take ~1–2 ms on `@MainActor`, avoiding stale layout races with synchronous selection updates and tests.

### 2. Lifecycle-only supervisor summaries and memoized `consoleSavedProjects`
- **Decision**:
  - Track `supervisedLifecycleSummaries: [SupervisedProcess]` in `RuntimeStore` (updated inside `supervisedProcesses.didSet` only when process identity/lifecycle metadata—`id`, `port`, `workspacePath`, `command`, `pid`, `pgid`, `state`, `exitCode`, `startedAt`—changes, with `logBuffer = LogRingBuffer()`). Keep `sidebarSupervisors` derived from it and bump `consoleSidebarVersion` only when `supervisedLifecycleSummaries` changes.
  - Memoize `consoleSavedProjects` on `consoleSidebarVersion` (`@ObservationIgnored private var cachedConsoleSavedProjects: (version: UInt64, value: [SavedProjectProjection])?`), and have `consoleSavedProjects` and `displayState(forHostProcess:)` read `supervisedLifecycleSummaries` rather than `supervisedProcesses`.
  - Keep `selectedSavedProcessState`, `resolveLogSelection()`, and `LogDrawerView` reading `supervisedProcesses` so retained logs and the popover log drawer remain intact.
- **Alternatives considered**: Removing `ProcessSupervisor`'s 100 ms `outputPublication`. Rejected because `LogDrawerView`, `ConsoleBenchmark`, and `ConsoleReplay` rely on `store.supervisedProcesses` reflecting buffered log growth even when the console window is closed. Isolating sidebar/detail observation achieves 0 ms UI churn during log ticks without breaking any existing contract.

### 3. Eliminate main-thread syscalls and redundant projection triggers on selection change
- **Decision**:
  - In `relaunchCandidateForSelectedProcess`, resolve process ancestry from `rawProcessSnapshotByPID` (`rawProcessSnapshotByPID[proc.pid]` and `{ rawProcessSnapshotByPID[$0] }`) instead of calling `portProbe.inspectProcess(pid:)` synchronously inside a SwiftUI view body.
  - Add `guard <property> != oldValue else { return }` to the `didSet` observers of `logSourceFilter`, `minimumLogSeverity`, `mutedLogTargetIDs`, `expandedStructuredLogEntryIDs`, and `expandedStructuredViewModes` so resetting UI state during target switches does not call `scheduleProjection()` four times when values are already at their defaults.
  - Guard `mutedLogTargetIDs.formIntersection(activeIDSet)` in `syncLogTargetsIfNeeded` so it only mutates when `mutedLogTargetIDs` actually shrinks.
  - In `RuntimeStore.resolveHostProcess(pid:)`, use the cached `processByPID` map for $O(1)$ lookup instead of scanning `allProcesses`.

### 4. Preserve mounted `LogViewport` and seed supervised targets immediately
- **Decision**:
  - In `ConsoleLogStreamView` (`ProcessConsoleWindowView.swift`), when `LogViewport.enabled`, keep `LogViewport(...)` permanently mounted in a `ZStack(alignment: .topLeading)` and overlay `emptyLogStateView` only when `entries.isEmpty` (matching how `detailView` preserves `logDetail` behind `ConsoleLogNotesView`). When `entries` becomes empty, `PagedLogView.apply` already recycles visible `NativeLogCell`s into `spare` so they are reused immediately on the next non-empty snapshot.
  - In `ProcessLogService.selectTargets`:
    - When `retainedEntries.isEmpty` and targets include live host processes, check `providedSupervised` first to see whether any target already matches an active supervised process with buffered lines.
    - For matched supervised targets, seed buffered entries immediately via `enqueueEntries(..., flushImmediately: true)` **before** publishing any empty attaching snapshot, sharing a single formatted timestamp string for the batch (avoiding 2,000 redundant `localtime_r` calls) and avoiding the initial empty-state flash.
    - Only call `await supervisor.allSupervisedProcesses()` after immediate seeding (or when `providedSupervised` had no match) to reconcile any lines appended between snapshot capture and actor entry, without duplicating lines (`totalAppended` watermark).
    - Fix `ProcessLogService.notifySupervisedProcesses` to use `proc.logBuffer.count` and indexed `retainedIDs` slicing instead of materializing `proc.logLines` (`Array(pages)`) twice per update.
  - In `ProcessLogService.startHostProcessStreams`:
    - For unsupervised host processes requiring Unified Log streaming, keep `publishSnapshot()` immediately after `inspectOpenFiles` so TTY notices and relaunch actions appear without delay, and start `consumeLive` alongside `fetchRecentEntries` inside `unifiedTask` (preserving `isAttaching` completion semantics and prompt cancellation via `cancelActiveStreams()`).

### 5. Bounded `LogStructuredContentParser` detection and coalesced `PagedLogView` refreshes
- **Decision**:
  - In `LogStructuredContentParser.mightContainStructuredContent(_ message: String)`:
    - Require `{` **and** `}` for JSON object candidates.
    - For `[`, require `]` **and** a plausible JSON array opening token after `[` + optional whitespace (`{`, `[`, `"`, `]`, `t`, `f`, `n`, or a number followed by `,`/`]`/whitespace rather than date/time punctuation like `/` or `:`). This filters out `[13/Dec/2026:12:00:00 +0000]`, `[nodemon]`, `[INFO]`, and `[webpack]` in $O(1)$ per bracket without waking `actor LogDecorations`.
  - In `LogStructuredContentParser.detectBadgeInfo(in message: String)`:
    - Run `findFirstValidJSON` first. If JSON starts at `message.startIndex`, skip `findFirstValidSQLStart` completely; if JSON starts at `jsonRange.startIndex > message.startIndex`, only scan `String(message[..<jsonRange.startIndex])` for an earlier SQL statement.
    - Bound `findFirstValidJSON` with a maximum candidate attempt budget (e.g., 24 failed `JSONSerialization` checks) and maximum candidate slice size (e.g., 256 KB) so unquoted deeply nested JavaScript object dumps cannot trigger $O(N^2)$ allocations/parsing.
  - In `PagedLogView.scheduleRefresh()`:
    - Coalesce rapid back-to-back badge completions over a short frame tick (~16 ms) when multiple visible rows resolve concurrently instead of running one full `update(anchor:)` per cell.

### 6. Default `scripts/bundle-app.sh` to `release`
- **Decision**: Change `CONFIG="${1:-debug}"` to `CONFIG="${1:-release}"` in `scripts/bundle-app.sh` so local app bundles are built with Swift optimizations by default, while `./scripts/bundle-app.sh debug` remains available when debugging.

## Risks / Trade-offs

- **[Risk] `consoleSavedProjects` returns `SupervisedProcess` entries with an empty `logBuffer`** → **Mitigation**: Verify all callers of `consoleSavedProjects` (UI and tests) only inspect lifecycle/identity fields (`state`, `pid`, `pgid`, `command`, `port`, `workspacePath`, `isRunning`). `selectedSavedProcessState` and `resolveLogSelection()` continue reading `supervisedProcesses` directly for retained logs.
- **[Risk] Tightening `mightContainStructuredContent` could miss an unusual JSON array format** → **Mitigation**: Match all valid RFC 8259 JSON array first-value tokens (`{`, `[`, `"`, `-`, `0`–`9`, `t`, `f`, `n`, `]`) after optional whitespace, rejecting only non-JSON characters (like letters other than `t`/`f`/`n` or digits immediately followed by `/` or `:`), and cover edge cases (`[1, 2]`, `[true]`, `["a"]`, `[{"k":1}]`, `[]`, `[13/Dec/2026:...]`, `[nodemon]`) in unit tests.
- **[Risk] Skipping `await supervisor.allSupervisedProcesses()` before initial seed could miss lines emitted in the few milliseconds between click and `selectTargets`** → **Mitigation**: Keep the `totalAppended` watermark and immediately reconcile any delta via `supervisor.supervisedProcess(id:)` (or `allSupervisedProcesses()` if unmatched) right after seeding so no lines are dropped or duplicated.
- **[Risk] `relaunchCandidateForSelectedProcess` using only `rawProcessSnapshotByPID` might miss an ancestor if `allProcesses` hasn't refreshed yet** → **Mitigation**: `relaunchCandidateForSelectedProcess` already falls back to `proc.commandLine` and `proc.workingDirectory` (lines 4803–4811), and `relaunchSelectedProcessSupervised()` still inspects live ancestors on click when the user actually triggers relaunch.
