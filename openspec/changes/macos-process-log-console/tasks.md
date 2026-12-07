# Tasks

## 1. Machine-Wide Process Inventory & Open FD Inspection (`CProcSupport` & `DevBarCore`)

- [x] 1.1 Add `devbar_fd_vnode_t` and `devbar_pid_open_vnodes` in `Sources/CProcSupport` (`PROC_PIDLISTFDS` + `PROC_PIDFDVNODEPATHINFO`), extend `PortProbing` and `PortProbe` with `scanAllProcesses()` (using isolated CPU delta tracking) and `inspectOpenFiles(pid:)`, and verify unit tests covering all-PID enumeration and open file descriptor inspection pass via `./scripts/run-tests.sh`
- [x] 1.2 Add `SystemProcess`, `ProcessOpenFile`, `StandardStreamAttachment`, and `ConsoleTarget` models in `Sources/DevBarCore/Models`, implement `FD 1`/`FD 2` target classification (regular file, `/dev/ttys*` TTY, `/dev/null`, pipe/other) and readable `.log` path discovery, and verify classification unit tests pass via `./scripts/run-tests.sh`

## 2. Multi-Source Process Log Streaming (`DevBarCore`)

- [x] 2.1 Implement `LogEntry`, `LogSourceKind`, `LogSeverity`, `ANSISanitizer`, and `UnifiedLogStreaming` (`UnifiedLogNDJSONParser` + `SystemUnifiedLogStreamer` for `/usr/bin/log show` backfill and `/usr/bin/log stream` live NDJSON with non-crashing status fallback), and verify unit tests for ANSI sequence stripping, NDJSON parsing, and restricted-access fallback pass via `./scripts/run-tests.sh`
- [x] 2.2 Implement `FileLogTailing` (`DiskFileLogTailer` reading trailing lines and live-tailing appended/truncated files) and extend `DockerCLIRunning` / `SystemDockerCLIRunner` with `streamLogs(executable:arguments:)` for `docker logs --tail 400 -f`, verifying live temporary-file tailing and mock container log stream tests pass via `./scripts/run-tests.sh`
- [x] 2.3 Implement the `ProcessLogService` actor aggregating Unified Logs, disk log tailers, `ProcessSupervisor` output (increasing `SupervisedProcess.defaultLogCapacity` to `2_000`), and Docker container logs into a bounded 5,000-entry ring buffer with external TTY metadata and clean stream cancellation on target switch, and verify multi-source streaming and ring-buffer eviction tests pass via `./scripts/run-tests.sh`

## 3. `RuntimeStore` Console State & Filtering Projections

- [x] 3.1 Extend `RuntimeStore` with `isConsoleWindowOpen` adaptive polling, `allProcesses` refresh when the console window is open, `selectedConsoleTarget`, sidebar filtering/sorting (`consoleScope`, `consoleSearchQuery`, `consoleSortOrder`), log console filtering/controls (`logSearchQuery`, `logSourceFilter`, `minimumLogSeverity`, `isLogTailPaused`, `clearConsoleLogs()`), and `openConsole(for:)` window-opener routing, verifying `RuntimeStore` console selection, filtering, TTY supervised relaunch, and polling interval unit tests pass via `./scripts/run-tests.sh`

## 4. Full macOS App Window, Split-View Console UI & Bundle Integration

- [x] 4.1 Update `Resources/Info.plist` (`LSUIElement = false`) and `Sources/DevBarApp/DevBarApp.swift` (`NSApp.setActivationPolicy(.regular)`, `applicationShouldTerminateAfterLastWindowClosed` returning `false`, `applicationShouldHandleReopen` window reopen handling, and primary `Window("DevBar Console", id: "console")` scene), and implement `ProcessConsoleWindowView` (`NavigationSplitView` process/container sidebar, metadata header, external TTY relaunch banner, severity/source/text filter bar, pause/copy/clear controls, and monospaced live log viewer), verifying `swift build --build-system native --disable-sandbox` succeeds cleanly
- [x] 4.2 Add a `Console` launcher button and per-port / per-Compose-stack `Logs` deep-link buttons in `MenuBarPopoverView` that focus the Process Log Console window on the selected process or container, update `README.md` with documentation for the windowed Process Log Console, and verify both `./scripts/run-tests.sh` and `./scripts/bundle-app.sh` succeed with `LSUIElement` set to `false` in `build/DevBar.app/Contents/Info.plist`
