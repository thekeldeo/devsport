# Design

## Context

Code review at f242387. The archived [opening study](../archive/2026-12-12-optimize-log-viewer-performance/performance.md) recorded busy reopen input improving from 291.8 to 216.4 ms and busy menu target input from 302.8 to 286.9 ms. Its initial 400 lines and requested 5 ms sleeps rarely exercise eviction. The later npm burst test checks the last 5,000 of 50,000 lines and publication count without rendering a window. Neither measures current sustained frame time. The following are code costs and hypotheses to profile.

| Path | Observed cost | What to isolate |
|---|---|---|
| ProcessSupervisor and DomainModels.LogRingBuffer | 64 KiB reads already batch supervised lines, but Array.removeFirst shifts survivors at 2,000 and shared snapshots can force copies | Producer write stalls, bytes moved, drawer open vs closed |
| ProcessLogService | Host inspection precedes supervised seeding. Docker and Unified deliver individual records. Default 100 ms flush creates Array(entries.suffix(keep)) and appends into it | First retained paint, source lag, allocations and actor queue age |
| RuntimeStore | Each callback schedules a main task. Filter has a fast path and incremental matching but can copy its result. selectedLogTargets can rebuild stopped-process entries | Main work per publication and redundant sidebar invalidations |
| Search | Cache key uses count and endpoints, so different interior rows can alias. A changing tail rebuilds the occurrence list. stepSearchMatch builds it again | Dense Find, same endpoints with changed mute/filter, Prev/Next |
| ProcessConsoleWindowView | Lazy rows already use equality. Body requests badges including JSON validation. Tail changes call scrollTo or count an unseen suffix. Caches clear wholesale at capacity | Layout, text, parsing, cache cliffs and anchor movement separately |
| Other sources | DiskFileLogTailer polls at 250 ms then reads to EOF. Docker joins partial strings. LogDrawerView enumerates a new array with offset IDs and watches count | Arrival latency, long partial lines, rollover and idle energy |

At 10,000 rows, 20 additions per 100 ms imply 9,980 survivors per flush and up to 100,000 message visits per second for a stable Find query. Processing just 20 new messages gives a theoretical 500× reduction in message visits. This says nothing yet about elapsed time, especially when layout dominates. At 2,000 lines/s the same 100 ms batches yield only 50× fewer visits. Keep both workloads.

## Goals / Non-Goals

Optimize time to visible output, useful throughput, typing and scrolling together. Keep macOS 14, Swift 6, public snapshot compatibility, full-text access, 2,000 supervised replay and 5,000 single / 10,000 merged entries. Preserve Node/npm stdout isolation, external terminal limitations, source precedence, per-source ordering and current merged acceptance order. No new persistence, dependencies, lossy sampling or feature removal.

## Decisions

### 1. Define the comparison before optimizing

Extend ConsoleBenchmark, ConsoleTrace and the Python driver with a release-only deterministic replay and real window. Freeze a baseline with identical instrumentation on the starting revision. Pin the same Mac, OS, power mode, display, 1120 × 720 window, fixture seed and build flags. Use the archived native SwiftPM recipe. Alternate baseline and candidate, ten paired trials for release gates, with 5 s warmup for steady runs. Record achieved rates independently of UI progress. Keep cold launches separate.

Run separate 60 Hz and 120 Hz trials on the same ProMotion Mac. Request each cadence on the benchmark window without changing system settings. Record the screen maximum, requested rate, observed display-link intervals and actual scroll movement separately. A measured 60 Hz callback on a 120 Hz panel is valid for the 60 Hz window trial. Label it explicitly. Calibrate on a lightweight scrolling view before each run. If the system limits the calibration rate, report the requested rate as unverified and retry when available. Count slow frames under load against the original target.

| Requested window rate | Target during continuous scrolling | Frame budget | 99% interval limit |
|---|---:|---:|---:|
| 60 Hz | 60 FPS | 16.67 ms | 33.4 ms |
| 120 Hz | 120 FPS | 8.33 ms | 16.7 ms |

Keep the existing 60 Hz spec gate. Use the same two-frame tolerance at 120 Hz as an additional engineering check. Report achieved FPS and single-frame misses separately so a steady 60 FPS result cannot be reported as 120 FPS. Keep input and tail latency targets unchanged across rates. Verify the driver with synthetic traces for each cadence and compare baseline and candidate only within the same rate.

| Exercise | Fixture and acceptance |
|---|---|
| Opening and switch | Repeat all six original cases plus slow inspection and stopped replay. Retain archived opening budgets, aim for median busy target input below 200 ms and first seeded paint within 100 ms of warm selection. |
| Live | Fill 5k single and 10k four-source buffers. Run 200 and 2,000 lines/s aggregate for 60 s each at 160 UTF-8 bytes/record, every tenth JSON, twentieth SQL instead, ANSI and Unicode included. Script tail, continuous scroll, pause, typing, resume and selection in separate timed intervals. Enforce spec gates for both. |
| Search | At 10k, use absent, rare and dense queries, successive edits, Find and Filter, mute and expansion. Target p95 final consistent result within 100 ms of final edit and p95 navigation to visible match within 50 ms. |
| Overload | Replay 50k lines then exit, block display for 500 ms, restore and verify exact suffix within 500 ms of the later of last accepted line or unblock. Ramp 2k, 5k, 10k, 20k, 50k lines/s for 30 s each to find highest sustainable rate meeting live gates. |
| Resource stress | Ten minutes of rollover, repeated open/close, drawer, 64 KiB rows, 1 MiB partials, malformed JSON, nested expansion, resize and copy. After warmup compare median resident memory in minutes 3 and 10 at fixed payload mix, require growth under 10% and no accumulating tasks. Record idle CPU, wakeups, peak memory and CPU per MB. |

Use producer timestamps and sequence IDs, read, accept, publish, main apply, layout and display acknowledgements. Sample newest emitted ID at fixed 50 ms intervals while following and time until that ID or newer is drawn. Include stalled samples. Separate file write-to-read and external tool delays from internal latency. Use display-linked sampling of actual scroll movement and frame intervals, input event to updated field display, and a separate main heartbeat. Label app display proxies explicitly. Record p50/p95/p99, worst gap, missed frames, counts, queue depths, allocations and per-trial variation. Never trace payloads. Compare medians of trial percentiles, investigate any failing trial, reject systematic regressions beyond run variation in opening, resource use or producer throughput.

For 100×, time 1,000 wrapped Next/Prev operations after warming a fixed 10k Find index with two matches per row. Compare the same command through resolved target ID, excluding drawing, consume a checksum and verify identical destinations. Report paired elapsed ratios and separate end-to-display results. Also compare 20-line append work at capacity. A 100× timing claim requires a measured baseline/candidate ratio of at least 100 for that named operation. Report misses and residual costs honestly.

### 2. Separate capture from display

    supervised / file / Docker / Unified
        --> bounded source batches --> ordered session pages
        --> filter and search worker --> latest complete revision
        --> main actor --> reusable visible rows

Seed verified supervised targets immediately with a replay watermark and subscribe in the same serialized transition. Reconcile concurrent chunks by process incarnation and cumulative totals. Probe descriptors concurrently for additional eligible sources. Never briefly show mixed ancestor output while resolving Node policy. For uncertain identity retain existing checks. Separate descriptor lookup from replay construction and keep inventory refresh independent.

Frame raw bytes before decoding across split UTF-8 and CRLF. Preserve source-specific blank lines, ANSI handling, EOF, rotation, backfill and error semantics. Use bounded reads and batched demand-driven adapters for Docker and Unified, file change notifications with polling fallback and inode reattachment. Start with 64 KiB or 256 records per batch, forward sparse reads immediately. Bound per-source outstanding batches, rotate fairly and measure writer blocking. Avoid default unbounded streams before the service. Drain pipes independently of rendering. A sustained producer above capture capacity can experience backpressure. Never hide that by dropping records. Arbitrary unterminated input still costs its actual bytes, track separately from queue overhead.

Use fixed-size pages (start at 128 entries) with head offsets, immutable sealed pages and a small mutable tail for both rings. Share page references, copy at most boundary pages plus a small directory on publication. Preserve ordered Codable lines and totals, materialize arrays only at explicit compatibility boundaries. Trim oversized batches before expensive enrichment where retention allows. Avoid slices pinning large expired storage. Assign sequence once at acceptance. Carry session, clear epoch, revision, retained bounds, source status and pages together.

Start sparse delivery promptly and coalesce continuous traffic on a 16–33 ms cadence with one outstanding main delivery and one replaceable newest revision. Stop timers at idle. From the last applied revision derive expired prefix and appended suffix, including skipped revisions. On no overlap replace from current pages once. Never discard an unconsumed delta. Flush final output before exit status. Reject late results after clear, close, restart or target changes. Hidden views avoid presentation work while existing capture and lifecycle policies continue. Shortening the current timer alone would multiply array and layout work.

### 3. Make search independent of drawing

First route navigation through the same index as the toolbar. Replace endpoint identity with session, revision and actual projection generation. Maintain ordered visible IDs and per-page occurrence counts with prefix sums, rank lookup and per-row segment counts. Drop expired pages and evaluate additions only for stable parameters. Compute exact ranges on demand for displayed text. Keep active identity by sequence, segment and occurrence across prefix removal. If expired, select the next surviving match with wrap. A true query change resets navigation.

On query, source policy, severity, mute or mode changes run one cancellable worker scan on frozen pages. Yield between pages, cancel obsolete parameter generations and merge arrivals since the scan watermark before publishing. Do not restart on every append. Publish a coherent result with its query and revision, indicate pending work, disable stale navigation and bind actions to the displayed revision. Preserve metadata-only filtering, Unicode case-insensitive matching and expanded payload order. Patch one expanded segment on toggle. Avoid a global substring index until measured cold scans warrant its memory cost.

### 4. Replace the hot list, keep the console shell

Let native scrolling follow the window's current display up to 120 Hz. Keep the 16–33 ms log delivery cadence independent of scrolling so the viewport can move between data updates. For custom drawing, use a window-bound display link while movement or pending drawing requires it. Adapt to screen changes and system refresh limits without forcing a minimum rate in production. Stop callbacks when idle, hidden or closed. Test moving the window between 60 Hz and ProMotion screens during scrolling and while paused. Verify position, selection, follow state and the absence of duplicate callbacks after a move.

Prototype NSViewRepresentable with an NSScrollView and reusable NSTableView cells against the same feed as SwiftUI. Use stable sequence IDs, grouped prefix removals and suffix insertions without animation. Avoid full reload, full-history height queries and whole-list identity diffs per flush. Measure AppKit internal row shifting at capacity. If it dominates, use a document view with paged height sums and a recycled visible range. Keep the simpler renderer if it meets budgets and the replacement fails to improve frame misses or main time beyond variation.

Measure wrapped text only for viewport plus one screen of prefetch. Cache by ID, width, font, appearance and expansion, estimate remaining heights and correct around the top ID and pixel offset. Follow once per applied revision. Distinguish programmatic movement from user scroll. Count unseen matching additions incrementally, clamp to retained unread rows. Keep pause independent of bottom detection. Find jumps take precedence over tail follow. On resize, expansion or eviction restore the anchor or oldest survivor. Use cumulative IDs for the drawer and observe total appended.

Move badge validation, JSON/SQL formatting, nested decoding and highlight preparation to cancellable workers. Return Sendable spans, apply AppKit colors on main and reject stale cell tokens. Bound caches by cost (start 16 MiB combined), cache misses, evict expired IDs and respond to memory pressure. Keep raw text usable while decoration arrives. Snapshot selected IDs, filters, metadata and pages on command, format copy and AI bundles off main, preserve clipboard ordering, 500-line fallback, file permissions and explicit launch behavior.

## Risks / Trade-offs

- Cell reuse can break keyboard focus, VoiceOver, text selection, context menus and nested scrolling. Gate replacement on interaction parity and accessible labels, actions and reading order.
- A blocked consumer can retain old pages. Limit in-flight work, cancel obsolete scans and measure live page owners after close. Row caps cannot bound bytes for arbitrary messages.
- More frequent updates may increase power use. Compare idle and busy wakeups with the drawer closed and open. Adjust cadence within freshness limits.

## Migration Plan

Land instrumentation first, then navigation, paged delivery, projections and renderer in independently reversible changes. Use a development switch to pair renderers without running both during timed trials. Compare exact results against a simple reference outside timed runs. Promote only after correctness, latency and resource gates pass. Revert the failing layer independently, retain traces and remove unused presentation paths once validated. No data migration.
