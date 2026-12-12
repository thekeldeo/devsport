# Tasks

## 1. Establish the opening baseline

- [x] 1.1 Instrument the open action, first frame, input response, discovery, mapping, sidebar publication and stream startup. Verify a release trace distinguishes each applicable stage without recording log contents.
- [x] 1.2 Document and run the six idle/busy opening cases in design.md. Record environment, workload, ten samples per case, variation, bottlenecks and numeric budgets before tuning. Verify the no-selection case measures input before any target is chosen.

## 2. Keep the sidebar interactive

- [x] 2.1 Coordinate automatic refreshes in RuntimeStore. Extend SpyConsolePortProbe with a controllable delay and verify overlapping polls converge on the latest scope, awaited refreshes complete and closed-window polling remains adaptive.
- [x] 2.2 Preserve available rows and current input during refresh. Add RuntimeStoreConsoleTests for query, tab and selection changes before releasing the probe. Verify visible typing and tab switching with the probe held.
- [x] 2.3 Guard delayed inventory and stream updates by window lifetime and target. Test close and rapid reopen for a Docker service, including late host callbacks, and verify menu bar updates still arrive.

## 3. Reduce measured opening costs

- [x] 3.1 Optimize costly inventory mapping or sidebar grouping identified in the trace. Verify release traces reduce measured work and tests preserve parent attribution, saved project ownership, sorting, ignore rules and tab filtering. Record trace evidence if neither contributes.
- [x] 3.2 If supervised output contributes, separate ordered output from redundant sidebar publications. Verify burst, exit, retention and stream-switch tests preserve ordered lines without duplication. Otherwise record the idle versus busy comparison supporting deferral.

## 4. Verify end-to-end results

- [x] 4.1 Run ./scripts/run-tests.sh and swift build -c release. Exercise retained reopen, pause and resume, search and structured expansion under output. Verify the viewport stays on retained rows while paused.
- [x] 4.2 Repeat the baseline protocol and publish paired results against the recorded budgets. Confirm the reproduced lag improves beyond run variation without delaying fresh results beyond budget. Investigate and retest any missed budget before marking complete.
