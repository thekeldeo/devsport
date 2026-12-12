# Console opening measurements

## Reproduction

Run these commands from the project root in an interactive macOS session. Each benchmark launch opens a temporary window with synthetic data. Rebuild normally afterwards to restore the regular executable.

```sh
swift build -c release --build-system native --disable-sandbox -Xswiftc -DCONSOLE_BENCHMARK
.build/release/DevBarApp target busy
python3 scripts/console-benchmark.py > measurements.csv
swift build -c release --build-system native --disable-sandbox
```

This machine runs macOS 27.2.1 on arm64 with Command Line Tools and no xctrace. The default Swift build service fails during initialization with “Unknown error parsing property list”. Native SwiftPM compiles the same sources in release mode. ConsoleTrace emits static signposts and an opt-in monotonic trace without log contents. The Python driver runs ten independent launches per case, retrying incomplete intervals crossing the preparation boundary. Each launch hosts the production SwiftUI console in an AppKit window at 1120 × 720. It omits menu bar rendering, Docker, user preferences and system discovery. The target case calls the same routing method as the menu before attaching the view. Reopen warms a previously visible supervised target. First opens with no selection. Each probe supplies 1,000 processes, 32 listeners and a controlled 120 ms discovery pause. A supervised source starts with 400 retained lines and appends one line per 5 ms requested sleep when busy.

## What the numbers mean

- First measures open action to first synchronous AppKit display return. Input measures open to the editable search field containing the requested text and a display pass. Response starts at the scripted binding change immediately after first display. These are application-side proxies, excluding keyboard routing and compositor presentation.
- Fresh measures open to the display pass following the first new refresh publication. It includes discovery, not a pixel-level assertion for each row. A 4 ms main-actor sampling loop records the maximum scheduling gap, including synchronous opening, through at least 350 ms and fresh display.
- Layout totals sum sidebar grouping intervals over that observation window. Mapping measures wall time including workspace awaits and can overlap other work. A trace on busy target open showed overlapping scan intervals and duplicate publications. Do not interpret stage sums as exclusive CPU time.

## Baseline and budgets before tuning

See baseline.csv for all 60 trials. Median open-to-input latency on first open was 200.4 ms idle and 202.1 ms busy (median absolute deviations 3.8 and 5.3 ms). The first display alone accounts for 168–170 ms. Reopen took 290–292 ms to input and explicit target took 299–303 ms. Worst sampled gaps were 212, 320 and 316 ms respectively. Busy output raised reopen sidebar grouping from 2 to 27 evaluations and from 1.8 to 23.2 ms total. Mapping took 4.8–13.9 ms across cases including awaits.

For this machine and fixture, target median first-open input below 194 ms in each load, exceeding baseline median absolute variation. Guard median reopen and target input at 320 ms and median fresh display at 430, 470 and 530 ms respectively for first, reopen and target. Require busy reopen grouping below 10 ms median. Record maximum gaps as diagnostics because a single scheduling outlier can dominate them.

## Paired results

Each cell shows baseline → optimized in milliseconds. Input and fresh display are medians. MAD is the median absolute deviation of open-to-input. Gap is the worst observed scheduling gap across the ten launches. See optimized.csv for the raw measurements.

| Opening | Load | Input | Input MAD | Fresh display | Worst gap |
|---|---|---:|---:|---:|---:|
| First | Idle | 200.4 → 185.8 | 3.8 → 7.5 | 400.4 → 392.6 | 212.2 → 201.2 |
| First | Busy | 202.1 → 189.4 | 5.3 → 2.3 | 402.4 → 401.8 | 210.1 → 197.5 |
| Reopen | Idle | 289.8 → 204.6 | 9.9 → 12.7 | 425.5 → 365.9 | 308.2 → 224.5 |
| Reopen | Busy | 291.8 → 216.4 | 10.1 → 5.5 | 437.7 → 386.4 | 320.4 → 227.4 |
| Menu target | Idle | 298.5 → 294.8 | 10.3 → 13.4 | 475.8 → 457.3 | 316.3 → 311.6 |
| Menu target | Busy | 302.8 → 286.9 | 6.7 → 8.2 | 491.0 → 471.4 | 313.2 → 305.1 |

All median budgets passed. First-open gains exceeded each run's MAD. Menu target idle input changed within run variation and its binding-to-field median rose from 28.6 to 43.4 ms. The longest busy target fresh display was 530.2 ms. Background test activity overlapped some optimized runs. Results describe this controlled workload and do not isolate the effect of any single change.

The console now skips the full PID lookup table used only by menu bar grouping. Idle reopen layout cost fell from 1.8 to 1.4 ms. Direct supervised chunks plus throttled drawer and sidebar updates reduced median busy reopen grouping to six calls and 4.3 ms. Busy target grouping dropped from 9.4 to 3.5 ms. Mapping remained under 9 ms median across the optimized cases, so a further worker migration was unnecessary for this fixture.

Additional release checks use `.build/release/DevBarApp tabs idle` and `.build/release/DevBarApp controls busy` with the benchmark flag. Tab and editable field updates landed between scan start and end. Paused log offset remained 8,725 points as retained entries rose from 477 to 561. Resume moved to 13,165.5 points. Filtering to one JSON row and expanding its structured payload succeeded during live output.
