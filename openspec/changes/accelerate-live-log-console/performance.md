# Console performance measurements

## Reference

The starting revision was f2423873dc3bd10d7fdca7e759e508e26c8210bd with benchmark-only instrumentation. Trials used macOS 27.2.1 (26B131), arm64, a built-in ProMotion screen reporting a 120 Hz maximum, battery power at start, and an 1120 × 720 point window. A requested 60 Hz window cadence runs on that same panel. The harness measures movement on a simple scrolling view for two seconds before each live run. A calibration outside 10% of the request is reported as unverified. The script does not change display settings.

Run from the repository root with a graphical session. The benchmark build opens test windows. Archive the instrumented executable before changing production code for same-machine paired comparisons.

```sh
swift build -c release --build-system native --disable-sandbox -Xswiftc -DCONSOLE_BENCHMARK
python3 scripts/test-live-console-benchmark.py
python3 scripts/console-benchmark.py > baseline-opening.csv
cp .build/release/DevBarApp /tmp/devbar-original-f242387
for hz in 60 120; do
  python3 scripts/live-console-benchmark.py /tmp/devbar-base-$hz /tmp/devbar-original-f242387 --hz $hz --trials 1 --cases live
done
```

## Opening

[Raw opening trials](baseline-opening.csv) include ten launches per combination of mode and load. Medians in milliseconds below are independent for each column. First and input use the open action as origin. Response starts at the binding edit. Fresh ends at the first display after inventory update. Layout is cumulative grouping time and mapping can overlap other stages.

| Mode | Load | First | Input | Response | Fresh | Layout | Mapping |
|---|---|---:|---:|---:|---:|---:|---:|
| First | Idle | 148.1 | 172.6 | 26.4 | 378.8 | 1.2 | 4.8 |
| First | Busy | 145.4 | 173.1 | 26.6 | 380.0 | 1.2 | 5.5 |
| Target | Idle | 243.8 | 274.4 | 25.8 | 438.3 | 1.4 | 4.4 |
| Target | Busy | 245.1 | 283.0 | 43.4 | 498.1 | 3.6 | 7.3 |
| Reopen | Idle | 146.9 | 214.5 | 67.2 | 358.7 | 1.5 | 4.8 |
| Reopen | Busy | 144.3 | 207.0 | 65.9 | 436.2 | 4.5 | 10.4 |

## Full buffers

Each pre-change diagnostic uses one 60-second run after a five-second warmup with 5,000 or 10,000 retained rows. The final suffix is checked by ordinal. The input metric uses an editable field and a display pass. The display proxy samples the latest emitted ID every 50 ms and waits for the log session to reach that ID and an AppKit display pass. It cannot prove composited pixels or row visibility. The scroll metric tracks changes in the clip view origin. One-frame misses count movement intervals above 1.5 frame periods. Two-frame misses count movement intervals over 33.4 ms at 60 Hz and 16.7 ms at 120 Hz. Do not treat these single trials as paired release results.

[Raw traces](baseline-live.txt.gz) and [per-run metrics](baseline-live.json). All eight calibrations reached the requested cadence within tolerance. Every retained suffix matched. Tail delay is dominated by the wait from acceptance to publication.

| Hz | Sources | Lines/s | Calibration FPS | Scroll FPS | One-frame misses % | Two-frame misses % | Input p95 ms | Display proxy p95 ms | First accept to queue p95 ms | Queue to applied p95 ms |
|---|---|---|---|---|---|---|---|---|---|---|
| 60 | 1 | 200 | 59.6 | 42.3 | 26.9 | 20.0 | 54.0 | 145.2 | 107.0 | 7.6 |
| 60 | 1 | 2000 | 60.0 | 41.0 | 28.4 | 21.9 | 63.1 | 144.3 | 108.1 | 6.6 |
| 60 | 4 | 200 | 60.1 | 36.2 | 33.0 | 25.5 | 58.9 | 148.8 | 107.2 | 8.1 |
| 60 | 4 | 2000 | 60.0 | 36.2 | 33.2 | 25.5 | 49.3 | 147.8 | 108.2 | 6.6 |
| 120 | 1 | 200 | 120.2 | 81.3 | 19.5 | 12.5 | 61.2 | 137.4 | 107.1 | 7.0 |
| 120 | 1 | 2000 | 118.7 | 82.7 | 18.5 | 12.2 | 51.4 | 137.9 | 108.0 | 6.7 |
| 120 | 4 | 200 | 120.0 | 68.6 | 26.1 | 16.8 | 51.8 | 145.4 | 107.2 | 7.4 |
| 120 | 4 | 2000 | 118.4 | 67.4 | 28.5 | 17.8 | 65.9 | 141.0 | 108.2 | 6.8 |

## Warm Find navigation

A diagnostic on 10,000 rows with two message matches each ran 1,000 alternating wrapped Prev/Next commands. The original code spent 158,655.16 ms resolving destinations. Reusing the toolbar index took 2.035 ms, about 77,955× faster for this CPU-only loop. The destination checksum was 10,001,500 on both. The first diagnostic preceded the longer warmup and calibration additions. This comparison excludes index construction, scrolling, drawing and input routing. It cannot establish a console-wide speedup. A regression test counts index builds across 1,000 navigation commands.

The [same-harness repeat](navigation.json) at 60 Hz measured 160,040 ms and 1.942 ms respectively with the same destination checksum. Background builds overlapped part of baseline collection. This single comparison is diagnostic only. Cold search still took about 160 ms on both builds.

## File notifications

Run `.build/release/DevBarApp file` with the benchmark build. [File trace](file.trace) measured 20 individual writes to a local file with a median 36.63 ms and p95 40.92 ms to the display pass after the matching revision. During the five-second idle period the tail loop received 2 wakeups. This measures tail-loop activity only.


## Real supervised pipe

A release Swift Testing comparison used `./scripts/run-tests.sh -c release --filter 'realPipeBurst|processLogServiceStreamsMultiTarget'` with the same peak-pending counter in an isolated f242387 source archive. The original callback took three arguments and the new one also receives the launch timestamp. Both runs captured a 50,000-line awk burst with no newline after the final record, preserving the exact 5,000-line console and 2,000-line supervisor suffixes. Producer exit was observed after 25.84 ms baseline and 25.62 ms candidate, within the 5 ms sampling interval. Both peaked at 7,189 pending raw records because the first partially expired read batch remains until flush. Only the retained suffix becomes entries. Mixed retained, supervised, Unified and Docker fixture replay passed on both.

## Asynchronous search

Three full-buffer Find edits (absent, rare, dense) took 287, 182 and 192 ms to a consistent index in the first worker implementation. Using UTF-16 search with a grapheme conversion fallback reduced these to 130, 38 and 60 ms. The cold absent query still exceeded the 100 ms goal. A subsequent adjustment preserves context during the first pending Find scan. Repeat in the integrated comparison before promotion.

## Renderer isolation

Run `DEVBAR_LOG_VIEW=table REPLAY_HZ=60 .build/release/DevBarApp live 4 2000 12` with the instrumented prototype, substituting swift and paged for comparisons. These are short development runs after faster publication and before native row tuning, using the same four-source feed and measured 60 Hz window cadence.

| View | Row body calls | Height requests | Main CPU seconds | Scroll FPS | Two-frame misses |
|---|---:|---:|---:|---:|---:|
| SwiftUI | 7651 | not exposed | 12.00 | 7.36 | 100% |
| NSTableView with hosted cells | 4231 | 89698 | 11.94 | 11.68 | 85.37% |
| Paged scroll view with hosted cells | 15449 | 8827 | 12.02 | 7.25 | 100% |

Faster publication overloaded all three. Paging reduced height requests by roughly 90%, but measuring hosted SwiftUI cells still consumed 374 of 1054 samples on the main thread. These results motivate native collapsed cells and viewport anchoring before promotion.

## Native collapsed rows and reading position

With native collapsed cells and a paged height map, the same short 60 Hz diagnostic reached 59.57 FPS with 0.47% of scroll intervals over 33.4 ms and 6.64% single-frame misses. It consumed 8.11 seconds of main CPU. The display proxy p95 was 43.76 ms and typing p95 was 58.33 ms, above the 50 ms gate. Full release gates remain outstanding.

`DEVBAR_LOG_VIEW=paged .build/release/DevBarApp live 4 2000 12 anchors` exercised the actual clip view. Manual scroll, paused prefix eviction, resize and JSON expansion all retained row 9,975 at offset 1 point. After all rows expired the top became row 10,101 at offset zero. Resume reached the bottom within two points. Find moved to the requested match near the middle of the retained range.

### Drawer

Run the benchmark build with `drawer`, then `drawer open`. Thirteen 500-line batches at 350 ms intervals produced 6,500 unique IDs on each path. Each check compared the full retained suffix with the expected line order. The open drawer stayed exactly 8 points from the document end (bottom padding) at all 13 checkpoints, including the nine replacements after reaching 2,000 records. Main thread CPU over the 4.55 s schedule was 22.06 ms closed and 249.30 ms open. These are single diagnostic observations including assertions. The drawer follows on every batch and freezes the retained buffer at copy time. `drawerLineIdentitySurvivesRollover` tests the copy order and retained IDs.

### Integrated sources

The native release build completed. The full Swift Testing run reported 126 tests, with the two external opt-ins skipped by default. Separate opt-in runs passed both. The real supervised shell completed its 50,000-line burst in 103 ms in the suite, with a peak 15,381 pending records. Both the 5,000-line visible suffix and 2,000-line supervisor suffix included the final unterminated line. The release benchmark's `file` mode seeded a real temporary file then verified 20 writes and 20 display acknowledgements.

For Docker, a disposable container using a local image and no network emitted two known records then exited. The production runner read both in order via logs --tail 400 -f. Unified Logging live stream and one-minute history both saw a unique public test token for the test PID. An initial fixture emitted a literal token expression, corrected before the passing run. To reproduce on a Mac with the local image and a running Docker daemon, run these from the project root.

```sh
id=$(docker run --network none -d --entrypoint /bin/sh redis:5.0.5 -c 'echo devbar-one; sleep 1; echo devbar-two')
DEVBAR_CHECK_DOCKER_ID="$id" DEVBAR_CHECK_UNIFIED=1 ./scripts/run-tests.sh --filter 'syntheticDockerSource|syntheticUnifiedSource'
docker rm "$id"
```

### Further tuning diagnostics

[Trace summaries](trials/diagnostics.json) and [compressed raw traces](trials/) record individual 120 Hz diagnostics on a 120 Hz panel. These runs were for comparing changes, separate from the ten alternating paired trials required before release. `opt` used 100 ms SwiftUI or 33 ms paged batching. `second` tried 60 ms SwiftUI with direct paged collection access in the lazy stack, or 40 ms paged. Both used 12 seconds at 2,000 lines/s with four sources. SwiftUI movement fell from 71.9 to 4.3 FPS. Reverted those changes. Paged movement fell from 113.4 to 111.0 FPS and display p95 increased from 46.5 to 56.8 ms. Returned to 33 ms.

`original` and `cand` compare f242387 and the intermediate paged build after splitting a cold scan across up to four cancellable workers. Absent, rare and dense query p50/p95/p99 were 159.51/182.11/182.11 ms originally and 22.49/50.65/50.65 ms afterward. The three samples give only a diagnostic maximum for p95. Navigation of 1,000 alternating steps took 157,622 ms versus 2.71 ms (about 58,200×) at identical checksum 10,001,500. This measures lookup and store updates in a tight loop, excluding scrolling or drawing. The 50k overload recovered in 131.53 vs 120.86 ms. Producer rates were 347,476 vs 309,440 lines/s, a potential regression requiring repeated trials.

### Software parity and renderer selection

```sh
for mode in swift paged; do
  output=$(mktemp -d)
  REPLAY_OUTPUT="$output" DEVBAR_LOG_VIEW="$mode" .build/release/DevBarApp live 4 2000 12 parity
done
```

Both paths passed selection, copy data-provider bytes, expansion and independent nested scrolling in the synthetic window. The nested clip moved 140 points without moving the outer list. Inspected the captured wrapped and expanded views. Both showed the final ID after full-capacity rollover, multibyte wrapping, SQL/JSON badges, an expanded nested array and the same selected rows. Native badges, header spacing and selected row borders differ. Native checks exercise command and shift events, row menu actions present, an accessibility label, document focus and command-C routing with clipboard writes intercepted. SwiftUI checks use selection state and the actual item provider, without sending a system key or executing menu actions. The check caught and corrected a lost native first responder and a stale SwiftUI bottom after rollover.

SwiftUI remains the default. The table prototype was removed. Paged remains available for testing only. Physical display switching, VoiceOver reading and traversal, native SwiftUI interaction through system menus and key equivalents, and full performance gates remain necessary before promotion.

The final 12-second diagnostic is labeled `third`. Deferring automatic process group expansion by 35 ms after initial filtering reduced first-character work. The field and group filter still update immediately. SwiftUI uses an array snapshot and moves to the new last ID after the lazy stack updates. Paged cells now stop measuring once the clip and padding are covered during manual scroll. The SwiftUI test reached 74.9 FPS, typing p95 35.92 ms, display p95 135.10 ms and 18.59% two-frame misses. Paged reached 118.05 FPS, typing p95 18.63 ms, display p95 48.87 ms and 0.95% two-frame misses. Both achieved 2,001 lines/s. These short diagnostics do not establish sustained results.

### Integrated opening diagnostics

Ten alternating pairs per mode with SwiftUI as the default. [Raw timings](trials/opening.csv) use binary 0 for f242387, 1 for the candidate before further inventory tuning. [Summary](trials/opening.json) includes deviation, median, nearest-rank p95/p99 and median paired baseline/candidate ratios. Each row compares millisecond medians except the input p95 and ratio.

| Mode | Load | Input median before → after | Paired ratio | p95 before → after | First | Response | Fresh |
|---|---|---:|---:|---:|---:|---:|---:|
| first | idle | 174.2 → 180.5 | 0.96× | 184.9 → 188.6 | 147.6 → 152.2 | 27.4 → 28.2 | 384.0 → 391.3 |
| first | busy | 174.8 → 176.7 | 0.99× | 183.7 → 180.3 | 148.3 → 149.3 | 28.3 → 26.7 | 390.1 → 385.7 |
| reopen | idle | 209.7 → 202.4 | 1.03× | 237.8 → 211.8 | 142.4 → 141.9 | 67.3 → 62.9 | 350.7 → 388.8 |
| reopen | busy | 205.9 → 209.9 | 1.01× | 216.8 → 216.1 | 142.9 → 144.1 | 68.3 → 66.9 | 407.1 → 398.5 |
| target | idle | 285.1 → 280.4 | 1.01× | 310.3 → 302.4 | 249.5 → 255.5 | 34.4 → 24.7 | 452.6 → 491.7 |
| target | busy | 294.0 → 287.6 | 1.03× | 306.1 → 312.1 | 247.7 → 248.1 | 49.0 → 36.0 | 515.0 → 486.2 |

All six archived opening budgets passed but the busy target missed the 200 ms stretch target. Its first display alone took 248 ms. Fresh inventory in idle reopen and idle target was about 38–39 ms slower than the baseline. Mapping including actor waits grew from 4–5 to 16 ms in those cases. This led to skipping nil workspace lookups and separating the sidebar's supervisor metadata from log-buffer publication. Port attribution now builds each supervised tree once per sidebar index instead of once per candidate port.

### Full-minute high-load pairs before sidebar tuning

One baseline and one paged candidate per rate, same 120 Hz panel, 4 sources, 2,000 lines/s total and 10,000 retained entries. All calibrations and final suffix checks passed. [60 Hz measurements](trials/60Hz-live-4-2000.json) and [120 Hz measurements](trials/120Hz-live-4-2000.json) include p50/p95/p99, worst gaps and ratios. Values below are before → after. A callback or display pass is an app-side proxy.

| Hz | Calibration FPS | Delivered lines/s | Scroll FPS | Single misses % | Two-frame misses % | Typing p95 ms | Display p95 ms |
|---|---|---|---|---|---|---|---|
| 60 | 60.24 → 59.97 | 2000.32 → 2000.29 | 37.23 → 59.94 | 33.78 → 3.73 | 25.41 → 0.00 | 58.62 → 18.59 | 146.31 → 49.94 |
| 120 | 118.60 → 118.68 | 2000.22 → 2000.29 | 65.24 → 116.83 | 30.89 → 2.63 | 18.26 → 1.75 | 88.51 → 13.94 | 145.67 → 45.66 |

The 60 Hz pair met all live thresholds. At 120 Hz the candidate missed the two-frame threshold, with p99 at 17.10 ms vs 16.7 ms allowed. Process counters collected during the 120 Hz pair show 57.65 → 42.70% CPU (one core = 100%), 93,376 → 90,512 KiB peak physical footprint, 231.57 → 316.04 interrupt wakeups/s and 1.19 → 1.52 idle wakeups/s. Interrupt overhead remains a concern. The candidate attributed 1,160 and 1,199 main CPU ms per synthetic MB at 60 and 120 Hz, including rendering and post-replay settling. No equivalent baseline main-thread counter was available.

In the 50k burst with 500 ms injected blockage, catch-up improved from 126.67 to 103.21 ms at [60 Hz](trials/60Hz-burst-1-50000.json) and 99.74 to 47.62 ms at [120 Hz](trials/120Hz-burst-1-50000.json). Synthetic producer throughput fell from 347,266 to 291,529 and 348,635 to 335,917 lines/s respectively. This path directly calls the supervisor actor, unlike the separately measured real pipe.

```sh
python3 scripts/console-benchmark.py "$base" "$candidate" > opening.csv
for hz in 60 120; do
  DEVBAR_LOG_VIEW=paged python3 scripts/live-console-benchmark.py "live-$hz" "$base" "$candidate" --hz "$hz" --cases live --trials 1 --sources 4 --rates 2000
  DEVBAR_LOG_VIEW=paged python3 scripts/live-console-benchmark.py "burst-$hz" "$base" "$candidate" --hz "$hz" --cases burst --trials 1
done
```

### Retest after sidebar metadata isolation and ANSI optimization

[Ten alternating pairs per opening case](trials/retest/opening.csv) and [distributions](trials/retest/opening.json), measured in a new session with the same hardware, OS build and battery power. The settings and interpretation match the opening table above.

| Mode | Load | Input median before → after | Paired ratio | p95 before → after | First | Response | Fresh |
|---|---|---:|---:|---:|---:|---:|---:|
| first | idle | 174.0 → 172.9 | 1.01× | 285.3 → 183.2 | 146.6 → 148.4 | 27.4 → 25.8 | 380.0 → 381.7 |
| first | busy | 167.3 → 174.7 | 0.96× | 184.5 → 186.5 | 146.9 → 152.1 | 26.1 → 26.4 | 373.1 → 382.5 |
| reopen | idle | 206.2 → 205.7 | 1.00× | 215.1 → 214.2 | 141.0 → 142.3 | 67.0 → 63.6 | 348.1 → 388.4 |
| reopen | busy | 209.2 → 202.2 | 1.06× | 219.1 → 211.7 | 141.8 → 142.7 | 69.2 → 63.5 | 397.3 → 379.8 |
| target | idle | 272.0 → 276.7 | 0.99× | 290.2 → 302.7 | 240.4 → 245.9 | 32.8 → 38.8 | 431.1 → 475.1 |
| target | busy | 286.7 → 280.6 | 1.03× | 310.1 → 293.6 | 244.0 → 243.4 | 44.0 → 41.1 | 489.0 → 472.9 |

Busy target input improved by 6.1 ms to 280.6 ms. The 200 ms stretch goal remains unmet. All archived opening budgets passed. Idle fresh inventory was still 40–44 ms slower on reopen and explicit target despite faster mapping. The latest logging change replaces scalar-by-scalar ANSI reconstruction with contiguous UTF-8 runs. Regression cases cover multibyte scalars, partial escapes, control sequences and long Unicode lines.

Inventory mapping itself improved from 7.49 → 3.41 ms for busy reopen and 6.81 → 3.15 ms for busy target. Additional traces for [idle reopen](trials/retest/reopen-after.trace) and [idle target](trials/retest/target-after.trace) show 50–54 ms between background scan completion and main-actor mapping. Delayed group expansion adds a second list update while the seed arrives.

The opt-in benchmark modes `seed` and `stopped` use a warm console with 400 retained records. Each probe verifies 400 delivered records before a forced display pass. For a supervised Python fixture with a deliberately slow file descriptor probe, SwiftUI reached that pass at [149 ms](trials/retest/seed-swift.trace) and paged at [169 ms](trials/retest/seed-paged.trace), beating inspection completion (~1,080 ms) but missing the 100 ms target. For an exited `/usr/bin/seq 1 400` job selected alongside a live host, the [SwiftUI](trials/retest/stopped-swift.trace) and [paged](trials/retest/stopped-paged.trace) times were 263 and 265 ms. The paged [anchor replay](trials/retest/anchors.trace) passed after tuning. These are individual diagnostic observations.

The updated Swift suite reported 128 tests, with two external opt-ins skipped by default. The seven Python driver checks passed. The normal native SwiftPM release build completed in 42.79 s. Its executable reached a finished launch with regular activation policy and exited with status 0 after a termination request directed only to the launched test PID. Remaining GUI replays use a separate copied benchmark executable.

### Sustained retest on the same panel

The latest individual pairs again used four sources for 60 seconds at 2,000 lines/s. All calibrations were within 10%. Ordered final suffixes matched exactly and achieved throughput was 2,000.29–2,000.33 lines/s. Before → paged results include app-side latency proxies.

| Requested | Scroll FPS | Two-frame misses | p95 typing ms | p95 display ms | Process CPU % | Interrupt wakeups/s | Peak footprint KiB |
|---|---|---|---|---|---|---|---|
| [60 Hz](trials/retest/high-60/60Hz-live-4-2000.json) | 36.37 → 59.95 | 25.08 → 0% | 54.65 → 18.48 | 146.12 → 47.28 | 53.52 → 38.27 | 170.79 → 247.55 | 96,513 → 91,664 |
| [120 Hz](trials/retest/high-120/120Hz-live-4-2000.json) | 66.84 → 117.06 | 18.30 → 1.23% | 55.31 → 17.13 | 150.17 → 47.48 | 56.27 → 38.75 | 229.50 → 331.93 | 93,504 → 81,936 |

The 120 Hz p99 movement interval was 16.76 ms, still above 16.70 ms. Paged reduced CPU and footprint but increased wakeups. Read each pair's compressed resource samples beside its JSON for the underlying process counters.

The script scrolls upward throughout an 18-second pause. The old view kept moving. The paged reader reached the oldest surviving row after about 4.9 seconds at this rollover rate and then stayed pinned as intended. FPS counts actual movement only. To compare equal spans, [the first four seconds](trials/retest/movement.json) show 36.60 → 59.93 FPS and 24.83 → 0% misses at 60 Hz. At 120 Hz this was 66.31 → 117.02 FPS and 17.87 → 1.30% misses. The shorter matched interval is supplemental.

In the latest synthetic 50,000-line overload pairs, [60 Hz](trials/retest/burst-60/60Hz-burst-1-50000.json) catch-up was 119.95 → 45.93 ms with 393,164 → 357,870 lines/s at the producer. At [120 Hz](trials/retest/burst-120/120Hz-burst-1-50000.json) it was 119.54 → 55.10 ms with 368,135 → 388,045 lines/s. Both met the 500 ms convergence goal. Producer changes have opposite signs, so there is no supported producer speedup claim.

The [paired search run](trials/retest/search-60/60Hz-search-4-200.json) verified 0, 1 and 20,000 matches, the filter and expansion controls, and checksum 10,001,500. Across three cold queries p50/p95/p99 were 158.47/183.32/183.32 ms before and 25.85/34.45/34.45 ms after (5.32× p95). For 1,000 warm navigation commands, elapsed time went from 154,981.35 to 2.68 ms (57,893×). This meets the 100× CPU lookup goal in this pair only. It excludes scrolling and drawing and does not measure navigation to a visible match.

The Python driver distinguishes live acceptance from intentionally replayed rows during the ten-minute stress case. Every fresh session adds four 2,000-row histories. A direct write can arrive while the old session is closed and before the new subscriber is installed. The driver reports those writes separately, requires every uninterrupted emit and acceptance to match, checks the full sequence increment at every reopen, and validates the executable's final message-by-message suffix check. The script accepts `--first-trial` to preserve alternating order when running the matrix in separate sessions, and saves results after each complete pair.

### Ten-minute memory and rollover test

At 60 Hz on the 120 Hz panel, both builds sustained 2,000.03 lines/s and passed the exact final 10,000-message suffix check. [Raw totals](trials/retest/stress-60/60Hz-stress-4-2000.json) and [minute medians in MiB](trials/retest/stress-60/minute-medians-mib.json) correspond to the per-second process samples beside them. The original live-only analyzer rejected both sequence counts. Reanalysis of the unchanged traces uses the service's first empty revision to delimit sessions, since an old subscriber can still accept a record after the main actor requests a reopen. All 60 resets and 480,000 replayed records reconciled on each path. Baseline had 660 emitted records without a separate live acknowledgement during reopen, paged had 120. These may also be included in replay. Neither path had a missing acknowledgement outside the transitions.

| Metric | Original | Paged |
|---|---:|---:|
| Median RSS minute 3 (MiB) | 259.76 | 178.31 |
| Median RSS minute 10 (MiB) | 248.91 | 207.88 |
| RSS change | −4.18% | +16.58% |
| Peak RSS (KiB) | 350,896 | 221,520 |
| Peak footprint (KiB) | 178,865 | 133,393 |
| Process CPU % | 47.94 | 46.93 |
| Interrupt wakeups/s | 202.05 | 256.14 |

The paged path missed the 10% RSS growth limit despite reducing peak RSS. Memory did not rise monotonically. The paged median reached 206 MiB in minute 6, dropped to 186 MiB in minute 8 and returned to 208 MiB in minute 10. This pattern alone cannot identify a leak. The decoration cache previously relied on NSCache limits and pressure eviction. The follow-up explicitly removes expired sequence pages and rejects late cache insertions from older windows.

### Cache expiration and opening follow-up

Newly applied revisions advance decoration expiration once per 128-record page and on clear. Cache entries for expired pages are removed on the worker. Stale requests can still produce frozen copy data, but cannot repopulate entries older than the retained window. A regression test covers early, late and reordered boundaries. On the sidebar, only a populated stream defers search expansion to protect the first visible keystroke.

The full Swift suite now reported 129 tests and the normal native build completed in 41.16 s. A second process-specific launch check verified the normal app and a clean exit. [Ten additional pairs per opening case](trials/expiration/opening.csv) met the archived budgets. The [timing distribution](trials/expiration/opening.json) shows that avoiding deferred expansion on an empty view did not solve the idle fresh inventory regression. Explicit target idle fresh display remained 429.2 → 473.5 ms, and reopen idle remained 352.0 → 390.3 ms. Busy fresh display was 495.4 → 483.3 and 402.5 → 386.8 ms respectively. Busy target input of 287.9 ms remains above the 200 ms stretch goal.

In a [ten-minute 60 Hz follow-up](trials/expiration/memory-60/60Hz-stress-4-2000.json), the paged build with expiration sustained 2,000.03 lines/s, retained exactly the latest 10,000 messages and reconciled all 60 reopens. Minute 3 → 10 median RSS was 175.69 → 182.68 MiB (+3.98%), inside the 10% limit for this trial. Peak RSS was 214,768 KiB, CPU 46.98% and interrupt wakeups 255.38/s. This was a standalone retest and cannot establish a reliable memory improvement by itself.

### Overload ramp

One 30-second pair per rung, using the paged build immediately before explicit decoration expiration. The harness checked all delivered ordinals and each final retained suffix. Each rate links to the full paired measurements. Before → after compares latency in milliseconds and moving FPS.

| Hz | Offered/s | Delivered/s paged | Typing p95 | Display p95 | FPS | Two-frame misses paged | Moving seconds paged |
|---|---:|---:|---:|---:|---:|---:|---:|
| 60 | [2,000](trials/retest/ramp-2000-60/60Hz-ramp-4-2000.json) | 2,001 | 56.3 → 19.5 | 145.9 → 50.6 | 36.2 → 59.7 | 0.00% | 4.92 |
| 60 | [5,000](trials/retest/ramp-5000-60/60Hz-ramp-4-5000.json) | 5,001 | 55.9 → 12.2 | 149.2 → 47.2 | 36.6 → 60.1 | 0.00% | 1.96 |
| 60 | [10,000](trials/retest/ramp-10000-60/60Hz-ramp-4-10000.json) | 10,003 | 51.7 → 14.7 | 152.2 → 49.8 | 36.6 → 60.2 | 0.00% | 0.96 |
| 60 | [20,000](trials/retest/ramp-20000-60/60Hz-ramp-4-20000.json) | 20,006 | 65.3 → 25.8 | 161.3 → 46.5 | 37.6 → 59.6 | 0.00% | 0.47 |
| 60 | [50,000](trials/retest/ramp-50000-60/60Hz-ramp-4-50000.json) | 50,013 | 58.2 → 11.5 | 197.8 → 47.5 | 41.9 → 60.9 | 0.00% | 0.16 |
| 120 | [2,000](trials/retest/ramp-2000-120/120Hz-ramp-4-2000.json) | 2,001 | 87.6 → 20.4 | 143.7 → 45.8 | 66.8 → 119.2 | 0.34% | 4.87 |
| 120 | [5,000](trials/retest/ramp-5000-120/120Hz-ramp-4-5000.json) | 5,002 | 60.8 → 20.9 | 142.3 → 45.9 | 67.7 → 120.2 | 0.00% | 1.96 |
| 120 | [10,000](trials/retest/ramp-10000-120/120Hz-ramp-4-10000.json) | 10,003 | 57.3 → 12.4 | 148.9 → 48.3 | 66.1 → 120.5 | 0.00% | 0.94 |
| 120 | [20,000](trials/retest/ramp-20000-120/120Hz-ramp-4-20000.json) | 20,006 | 62.2 → 16.5 | 160.6 → 45.3 | 69.8 → 114.0 | 1.79% | 0.49 |
| 120 | [50,000](trials/retest/ramp-50000-120/120Hz-ramp-4-50000.json) | 50,013 | 65.3 → 12.4 | 198.7 → 47.4 | 76.0 → 117.5 | 0.00% | 0.16 |

The maximum tested producer rate was 50,000 lines/s at both window cadences. The 60 Hz pair met the measured latency and frame limits at every rung. The 120 Hz series met the limits through 10,000 lines/s and missed the two-frame threshold at 20,000/s. At 50,000/s only 0.16 s of actual movement remained before the entire buffer rolled over. That point supports throughput and ordered retention, not sustained scroll quality. Full-minute results and the repeated-trial gate take precedence.
