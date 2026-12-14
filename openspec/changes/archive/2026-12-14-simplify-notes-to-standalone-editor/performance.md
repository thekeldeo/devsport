# Notes performance

## Method

The release ConsoleBenchmark harness hosts the full console in a 1120 by 720 AppKit window on an Apple M1 Pro with 16 GiB RAM and macOS 27.2.1. It seeds 400 supervised lines and opens Notes with memory-backed storage. Each fresh process inserts a 1 MiB ASCII mixture of JSON, SQL, Mongoose and stack frames using the native text input API, then inserts 100 individual characters 30 ms apart after each sample completes. Streaming trials request four lines every 20 ms (200 lines/s). The retention limit is 5,000 entries.

Timings start immediately before insertText and end after a main-actor yield and window.displayIfNeeded(). This measures input through the AppKit display pass, excluding OS clipboard transfer, physical display scanout and time waiting before input dispatch. p95 is the 95th sorted character sample. Layout counts are calls to the hidden PagedLogView.layout(), independent of log ingestion. One trial per condition is descriptive. The baseline ran alongside development and occasional debug builds, so scheduling noise may affect exact values.

Build with `swift build -c release --build-system native --disable-sandbox -Xswiftc -DCONSOLE_BENCHMARK` and run the resulting DevBarApp executable with `notes`, then `notes busy`. The baseline used the original scratchpad field editor selected via its placeholder. The replacement uses the standalone text view. Both insert at the current selection, call the same display pass and verify length 1,048,676 at the end.

## Original workbench

| Logs | Paste (ms) | p95 input (ms) | Hidden layouts |
|---|---:|---:|---:|
| Idle | 2725.54 | 6891.37 | 0 |
| Streaming | 2680.02 | 6975.37 | 0 |

The streaming source accepted 119,704 lines over 637.65 seconds (187.7 lines/s). Both baseline conditions were slow and neither produced hidden layout calls. These measurements do not establish hidden layout as the cause.

## Standalone editor

| Logs | Paste (ms) | p95 input (ms) | Hidden layouts | Editor draws while idle for 1 s |
|---|---:|---:|---:|---:|
| Idle | 43.39 | 4.66 | 0 | 0 |
| Streaming | 37.21 | 5.26 | 0 | 0 |

The streaming source accepted 1,260 lines over 6.71 seconds (187.8 lines/s). The new editor reached the initial display pass before syntax analysis completed in both runs. The renderer recorded zero hidden log layouts across each trial. To isolate editor drawing from input, caret blinking and highlighting, the harness relinquished keyboard focus after typing, waited 800 ms for deferred work and counted draws over the next second while the stream continued. No redraws occurred. The same load produced lower streaming p95 input latency.

The separate release check (`DevBarApp notes check`) passed with 19 fold regions. The sample's layout shrank from 208 to 144 points while preserving clipboard contents. The check also covered Unicode, document switches, undo and redo, rapid edits, marked text, keyboard folding, revealing matches, boundary edits, the native find bar, paused log anchor preservation and ordered resume.

For an isolated benchmark build, add `--scratch-path .build/notes-trial` to the build command and use `.build/notes-trial/release/DevBarApp`. This leaves the normal release executable intact.
