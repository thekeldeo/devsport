# Tasks

## 1. Establish reproducible release evidence

- [x] 1.1 Extend ConsoleBenchmark and ConsoleTrace with independent numbered producers and input, scroll, queue and display markers. Verify injected delays appear in the proper stage without recording message text.
- [x] 1.2 Add the design workloads, checksums and paired statistics to the Python driver. Verify it rejects incomplete traces, missing lines and producers that failed to reach the requested rate.
- [x] 1.3 Record the starting revision, environment, native build commands, raw baseline and stage breakdown in the performance report. Reproduce all six opening cases and full-buffer workloads before changing production behavior.

## 2. Remove repeated navigation and startup work

- [x] 2.1 Share the current search index between toolbar, rows and Prev/Next. Test equal endpoints with different interior rows, expanded text, wrap and zero matches. Verify 1,000 warm steps cause zero rebuilds and record elapsed speedup.
- [x] 2.2 Separate selected descriptors from retained replay in RuntimeStore. Test stopped saved targets with unchanged counts and verify toolbar redraws construct no replay entries.
- [x] 2.3 Seed verified supervised targets before slow inspection and reconcile by incarnation and watermark. Hold the probe in ProcessLogServiceTests and verify early display, concurrent output, descendant matching, Node restrictions and switch cancellation.

## 3. Bound capture and delivery

- [x] 3.1 Replace front removal in LogRingBuffer with paged storage. Compare randomized append, clear, rollover, totals and Codable round trips against an array reference in supervisor tests.
- [x] 3.2 Add paged session revisions to ProcessLogService and preserve explicit snapshots. Test partial-page eviction, oversized batches, 5k/10k limits and exact sequence equivalence. Count copied survivors for 20-line appends.
- [x] 3.3 Implement paced delivery and generation checks in RuntimeStore. Block main delivery across multiple rollovers, verify bounded outstanding revisions, final suffix, status, clear, exit and rapid reopen. Check idle timer shutdown.
- [x] 3.4 Batch Docker and Unified streams with bounded producer handoff. Verify split bytes, CRLF, ANSI, trailing fragments, cancellation, backfill and fair progress for a quiet service beside a flood in adapter tests.
- [x] 3.5 Add file notifications, bounded reads and polling fallback. Extend FileAndDockerLogStreamTests for rotation, truncation, multibyte splits and fallback. Record write-to-display delay and idle wakeups.
- [x] 3.6 Run the 50k real pipe burst and mixed source replay. Compare producer completion, queue high-water marks and exact suffixes with baseline. Document source timing and retention in README.

## 4. Move processing off the main actor

- [x] 4.1 Build incremental filtered IDs and per-page occurrence counts. Compare randomized filters, Unicode, metadata, muted targets, expanded segments and eviction against full recomputation. Verify stable updates inspect only additions.
- [x] 4.2 Coordinate cancellable query scans and catch-up with live revisions. Test rapid edits, stale completion, clear, active match eviction and sustained arrivals. Measure final result latency.
- [x] 4.3 Prepare badges, structured spans and highlights on demand with cost limits. Verify parser and highlighter parity, negative caching, malformed long input, cancellation and no stale decorations after reuse.
- [x] 4.4 Freeze command inputs and move bulk formatting off main. Extend selection and AILogExportService tests for rollover during copy, chronological order, presets, 500-line fallback and owner-only file access.

## 5. Isolate rendering and preserve interaction

- [x] 5.1 Drive the SwiftUI list and an independently selectable AppKit prototype from the same revisions. Measure row configuration, height queries, frame misses and main time at capacity. Exercise paged height lookup if native updates scale with history.
- [x] 5.2 Implement anchor restoration, grouped updates, unread counts and follow priority. Extend controls benchmark for pause across eviction, manual scrolling, Find, resize, expansion and one-step resume. Assert IDs and screen offsets.
- [ ] 5.3 Verify visual and accessibility parity on both paths with wrapped text, badges, nested scrolling, keyboard focus, VoiceOver, modifier selection, menus and copy shortcuts. Document renderer selection using the design gates and remove unused prototype or legacy code.
- [x] 5.4 Update drawer identity and tail tracking from append totals. Verify repeated 2,000-line rollover, latest line and copy order. Compare closed and open drawer CPU and document follow behavior.

## 6. Validate the integrated console

- [x] 6.1 Run ./scripts/run-tests.sh and the normal native release build. Exercise real supervised, file, Docker and Unified sources where available and record any unavailable checks.
- [ ] 6.2 Repeat paired opening, live, search, overload and memory trials. Publish raw measurements, percentiles, achieved throughput, elapsed ratios and remaining limits. Investigate and retest missed release gates before promotion. Restore the normal release executable and verify normal launch.
