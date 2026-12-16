# Design

## Context

RuntimeStore infers the tab, expands the group and sets selection before invoking the window callback. ConsoleBenchmark warms inventory for target, skips that for first and also preloads logs and shows a window for reopen. Their differences cannot establish causality.

## Goals / Non-Goals

Measure the incremental cost of targeting and protect meaningful first display. Exclude app launch, unrelated refresh redesign and universal hardware guarantees.

## Decisions

1. Preserve existing modes and add an ordinary mode with identical target preparation through Trial, calling openConsoleWindow instead. Use the same machine, OS, toolchain, release CONSOLE_BENCHMARK flags and fixture. Record revisions and raw CSV from scripts/console-benchmark.py with 20 valid trials per mode and load (idle and busy separately). Keep refresh validity checks, report retries and retain slow valid samples.
2. Compare Trial to FirstDisplay medians, nearest-rank p95 and paired differences by trial. Repeat the baseline batch to estimate noise. Assess 200 ms against each target median, reporting remaining milliseconds and tail separately. If the gap falls within batch variation, document uncertainty and avoid speculative edits.
3. Profile representative runs separately with macOS `sample` and timed trace spans around routing, selection/session setup, view construction, log layout and display. Restrict attribution to the pre-display interval and avoid double counting nested spans. If repeated work dominates, reuse inventory-derived results within that opening or coalesce redundant updates. Reject delaying selection or hiding logs to improve timing.
4. Alternate baseline and candidate binaries with the runner. Keep only repeatable gains beyond baseline variation with no repeatable regression in ordinary modes, input response, fresh display, first visible log or main-thread gaps after display. Measure the latter separately since max_gap_ms includes opening. Verify actual visible state alongside trace events.

## Risks / Trade-offs

Profiling overhead can distort timings, so use unprofiled batches for decisions. Reject stale deferred results after navigation. If measured unavoidable work leaves the goal out of reach, report dominant costs and residual gap and revert unsafe experiments.
