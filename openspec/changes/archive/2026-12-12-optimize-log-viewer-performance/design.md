# Design

## Context

ProcessConsoleWindowView signals visibility on appearance. RuntimeStore schedules an immediate refresh alongside polling and can restart a selected stream. Listener and full-process scans already run in a detached task. Process mapping resumes on the main actor. The sidebar reads computed saved projects and runtime layout, including ownership, sorting and grouping. Supervisor callbacks publish process arrays on the main actor before log batching. These are candidates for measurement.

## Goals / Non-Goals

Keep input responsive through first presentation and inventory publication. Preserve adaptive polling, process attribution, navigation and log semantics. Leave persistence, retention limits and the SwiftUI renderer unchanged.

## Decisions

1. Measure from the initiating open action, including menu bar routing before onAppear. Use Instruments and signposts without log contents to separate first frame, first visible response to scripted input, fresh sidebar display, scan, mapping, layout and stream startup. Measuring scan duration alone misses UI stalls. Run ten trials per case on the same Mac and release configuration with fixed inventory and output rate. Compare first open per launch, retained reopen and menu bar target under idle and busy output. Record median input latency, worst main-thread stall through fresh display and median freshness delay. Set numeric budgets from baseline before tuning, require improvement beyond observed variation for the reproduced lag and flag freshness regressions.
2. Keep available rows visible. Coordinate overlapping automatic refreshes with one in flight and one pending request for the latest scope. Preserve awaited manual refresh semantics. Check window generation and current target before applying console-specific asynchronous results, including late stream callbacks. Preserve shared menu bar updates. Cancellation alone cannot stop a synchronous probe already underway.
3. Use the trace to move expensive pure inventory transformations onto a worker with immutable Swift Sendable inputs. Publish coherent results on the main actor and apply current UI state there. Reuse stable grouping inputs across log-only updates where costly. Invalidate for inventory, project, ownership, preference and classification changes. Apply tab, sort, ignore and query changes immediately. Skipping full discovery risks breaking parent-runner attribution.
4. If supervisor traffic dominates, propagate ordered log deltas separately from coalesced sidebar metadata. Preserve immediate lifecycle transitions and flush pending output on exit. Dropping intermediate snapshots before consuming lines can lose bursts larger than the supervised buffer. Keep existing log rendering unless profiling warrants a separate change.

## Risks / Trade-offs

- Stale rows during discovery → validate live target identity before acting and reconcile disappeared items after refresh.
- Extra worker copies → compare allocation and main-thread traces with baseline.
- Scheduling noise → use controlled probe delays for correctness tests and separate release measurements for timing.

## Migration Plan

Ship measurement, refresh coordination and measured optimizations in separable commits. Revert individual optimizations if timing or behavior regresses. No data migration is needed.
