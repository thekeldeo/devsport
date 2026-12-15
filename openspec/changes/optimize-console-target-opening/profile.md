# Opening profile

Two release batches require median savings of 110–117 ms idle and 109–110 ms busy to reach 200 ms. Each row below is a separate diagnostic opening. Times in milliseconds partition Trial through FirstDisplay, rounded independently.

| Mode | Load | Routing through selection | Hosting | Order front | Display |
| --- | --- | ---: | ---: | ---: | ---: |
| ordinary | idle | 0.12 | 21.24 | 92.04 | 101.04 |
| target | idle | 2.25 | 22.49 | 136.37 | 156.78 |
| ordinary | busy | 0.10 | 21.74 | 90.79 | 97.45 |
| target | busy | 1.71 | 20.52 | 134.28 | 164.16 |

Target tab inference, group expansion and selection took 0.52, 1.57 and 0.16 ms idle and 0.47, 1.14 and 0.10 ms busy. Sidebar layout was nested in ordering (1.1–1.8 ms). Two log viewport layouts inside display totaled 0.21 ms idle and 0.26 ms busy. Neither accounts for the gap.

For separate idle launches of each mode, attach macOS sample to the benchmark PID about 120 ms after launch for one second at 1 ms intervals. Restrict interpretation to the synchronous openConsole / openConsoleWindow stack under ConsoleBenchmark.run. Of 358 target samples under the window callback, two WrappingLayout.sizeThatFits stacks contained 23 and 16 samples in ideal subview measurement. This is a candidate for reuse across layout proposals, though the samples include SwiftUI child work and do not establish recoverable time. No comparable large wrapping stack appeared in the ordinary control. Do not add sampled costs to the trace intervals.

## Candidate decision

Reject the WrappingLayout experiment. It reused ideal subview sizes via SwiftUI Layout.makeCache across size and placement proposals. The paired median candidate minus baseline first-display differences were +0.62 and +0.34 ms idle, −0.07 and +4.21 ms busy. Neither load showed repeatable savings above baseline variation. Idle first-log draw also moved later by 1–2 ms in both comparisons. The second busy batch showed slower input, fresh display and first log draw. No production optimization was retained.

## Reproduction and results

Run from the repository root in a logged-in macOS session. See environment.txt for hardware, OS, toolchain, base revision and executable hashes. Use the same release flags for each build and save separate binaries for paired runs.

```sh
swift build --build-system native -c release -Xswiftc -DCONSOLE_BENCHMARK --product DevBarApp
python3 scripts/console-benchmark.py --trials 20 > baseline.csv
python3 scripts/console-benchmark.py --trials 20 /path/to/baseline /path/to/candidate > paired.csv
.build/release/DevBarApp controls busy
scripts/run-tests.sh
```

Repeat each CSV command twice with distinct filenames. The runner starts a fresh process per trial and alternates binary order. Both ordinary and target warm the same inventory without previously showing the console. First skips warming and reopen preloads logs. Busy injects live supervisor output. The 320 baseline and 640 paired launches all passed refresh validity checks without retries. Keep slow samples. Compute median and nearest-rank p95 (19th sorted value of 20) by mode and load. Pair by trial within batch and load before taking the median of differences.

| Target | Batch 1 median / p95 ms | Batch 2 median / p95 ms | Paired overhead vs ordinary ms | 200 ms median goal |
| --- | ---: | ---: | ---: | --- |
| Idle | 317.0 / 326.5 | 310.3 / 320.8 | 117.6 / 116.2 | Missed by 110–117 ms |
| Busy | 310.2 / 326.5 | 309.3 / 321.8 | 112.2 / 116.5 | Missed by 109–110 ms |

See baseline1.csv, baseline2.csv and baseline-summary.csv for the original batches. The 0.9–6.7 ms target median shifts are small relative to the observed differences. The 200 ms goal would require eliminating nearly all of the extra window presentation cost. These measurements establish no feasible route to that goal on this fixture. They cannot establish a universal floor.

In paired1.csv and paired2.csv binary 0 is the control and 1 is the rejected candidate. Both added the same diagnostic stages and selection checks after the initial baseline batches. Compare only within each pair. See paired-summary.csv for all timing and responsiveness comparisons. First display ends at synchronous window display return. First log measures the first visible native cell draw callback relative to Trial, blank when no cell draws. Neither records physical screen presentation. Post-gap measures the longest main-actor polling interval after first display, including fixture checks. These timings depend on machine load, SwiftUI cold initialization and scheduling. A future experiment would need to isolate specific detail view work within ordering and display while maintaining the visible selection.

The project Swift test runner passed 175 tests including ordered output, target switching and pending search. The busy controls fixture passed pause, resume, filtering and expansion checks.
