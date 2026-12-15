# Tasks

## 1. Launch capture

- [x] 1.1 Replace npmLaunchKeepsOnlyStdout with exact mixed-output assertions. Use temporary node and npm executables to cover direct and deferred routing, both login noise streams in deferred mode, and immediate nonzero exit with unterminated stderr before attachment.
- [x] 1.2 Update ProcessSupervisor and CProcSupport spawn routing together to merge both command descriptors into one pipe and close the spare descriptor after login. Preserve non-Node behavior and EOF flushing.

## 2. Console and verification

- [x] 2.1 Test ProcessLogService and RuntimeStore replay, live handoff and reopen for exited and active runs. Assert exact counts for unique and repeated lines, exclusion of file and Unified Log copies, and unchanged external terminal behavior.
- [x] 2.2 Preserve Node source filtering and ensure one supervisor feed per run across retained and live views. Correct the supervised relaunch hint in ProcessConsoleWindowView.
- [x] 2.3 Exercise numbered mixed-stream bursts through retention limits, verify ordered tail and batching, then run focused supervisor and console tests and the full swift test suite on macOS.
