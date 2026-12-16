# Tasks

## 1. Establish the baseline

- [x] 1.1 Add the matched ordinary control to ConsoleBenchmark and the runner. Capture first visible log timing and post-display gaps while preserving existing markers.
- [x] 1.2 Run two release batches of 20 valid trials per mode and load. Save environment, CSV, retries, medians, p95, paired differences and batch variation.

## 2. Isolate and reduce measured costs

- [x] 2.1 Check first-display selection, tab, expansion and Logs detail in the fixture. Extend RuntimeStoreConsoleTests for delayed discovery, rapid host-to-Docker reopen and stale output.
- [x] 2.2 Profile routing through display against the matched control. Quantify dominant work and the savings needed for 200 ms per load.
- [x] 2.3 Reduce confirmed redundant work in the dominant stage if reproducible. Document a no-change decision if evidence is insufficient.

## 3. Verify and report

- [x] 3.1 Run swift test and exercise busy output, ordered retained lines, pause/resume, target switches and search during discovery.
- [x] 3.2 For any candidate repeat paired release batches with alternating binaries. Reject regressions using the design criteria.
- [x] 3.3 Record results, uncertainty, remaining costs and the 200 ms verdict for each load alongside the benchmark instructions.
