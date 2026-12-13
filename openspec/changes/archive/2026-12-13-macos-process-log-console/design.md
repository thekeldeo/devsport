# Design

## Context

`DevBar` currently ships as a menu-bar-only macOS 14+ accessory app (`LSUIElement = true` in `Resources/Info.plist` and `NSApp.setActivationPolicy(.accessory)` in `DevBarApp.swift`). Process probing in `PortProbe` skips any PID without an open listening TCP socket, and `LogDrawerView` only renders a 300pt plain-text view for processes explicitly restarted through `ProcessSupervisor`. See `proposal.md` for motivation and `specs/*/spec.md` for behavioral requirements.

## Goals / Non-Goals

**Goals:**
- Run `DevBar` as a first-class windowed macOS app (Dock icon, `Cmd+Tab`, Dock-click reopen) while keeping the `MenuBarExtra` status item alive when the window is closed.
- Enumerate all running macOS processes via `libproc` only while the console window is open, preserving low-overhead background polling when closed.
- Provide unified, testable live log streaming for any arbitrary macOS process (and Docker containers) by combining macOS Unified Logging (`/usr/bin/log`), open disk `.log` / redirected `FD 1`/`FD 2` file tailing, `ProcessSupervisor` output pipes, and `docker logs -f`.
- Keep all new services protocol-driven and deterministic in `DevBarCoreTests` without requiring root privileges or unsandboxed `/usr/bin/log` execution during unit tests.

**Non-Goals:**
- Kernel extensions, `dtrace`, `ptrace` injection, or SIP-disabled TTY snooping on external terminal emulators (`/dev/ttys*`).
- Persisting multi-gigabyte historical log archives to SQLite; active log sessions use bounded in-memory ring buffers.

## Decisions

### 1. Hybrid Full macOS App + Persistent Menu Bar Lifecycle
- **Choice**:
  - Set `LSUIElement` to `false` in `Resources/Info.plist` and set `NSApp.setActivationPolicy(.regular)` in `AppDelegate.applicationDidFinishLaunching`.
  - Add a primary `Window("DevBar Console", id: "console")` scene in `DevBarApp` alongside `MenuBarExtra` and `Settings`.
  - Implement `applicationShouldTerminateAfterLastWindowClosed(_:) -> Bool { false }` so closing the console window leaves `DevBar` running in the menu bar, and implement `applicationShouldHandleReopen(_:hasVisibleWindows:)` plus a window-opener callback registered on `RuntimeStore` so clicking the Dock icon or clicking **Console** / **Logs** in `MenuBarPopoverView` activates `NSApp` and opens/focuses the `"console"` window.
- **Rationale**: Gives users a standard macOS app in the Dock, Spotlight, and `Cmd+Tab` whose primary window is the Process Log Console, without breaking the always-available menu bar workflow.
- **Alternatives considered**:
  - *Keep `LSUIElement = true` and toggle `.regular` / `.accessory` dynamically on window close*: Causes jarring Dock icon pop-in/pop-out animations and hides the app from Spotlight/Dock launch expectations when closed.

### 2. Window-Scoped All-Process Enumeration & Vnode FD Inspection in `CProcSupport`
- **Choice**:
  ```text
  Console Window Open (isConsoleWindowOpen == true)
       |
       +--> PortProbe.scanAllProcesses() via devbar_list_pids + devbar_pid_snapshot
       |    + devbar_pid_cmdline (graceful nil fallback on EPERM system PIDs)
       |    Merged with bound TCP ports + supervised state -> [SystemProcess]
       |
       +--> Selected PID -> devbar_pid_open_vnodes(pid, ...)
            Inspects PROC_PIDLISTFDS + PROC_PIDFDVNODEPATHINFO:
              * FD 1 / FD 2 -> .regularFile(path) | .tty(path) | .nullDevice | .other
              * Any open vnode ending in `.log` or under `/Logs/` or `/var/log/`
  ```
  - Add `devbar_fd_vnode_t` and `devbar_pid_open_vnodes` in `CProcSupport` (`CProcSupport.h` / `CProcSupport.c`) using `proc_pidinfo(pid, PROC_PIDLISTFDS, ...)` and `proc_pidfdinfo(pid, fd, PROC_PIDFDVNODEPATHINFO, ...)`, recording `fd`, `open_flags`, `st_mode` (`S_ISREG` vs `S_ISCHR`), and `vip_path`.
  - Extend `PortProbing` (with default protocol implementations so existing test doubles remain source-compatible) with `scanAllProcesses() -> [RawProcessSample]` and `inspectOpenFiles(pid: Int32) -> [ProcessOpenFile]`. Use a separate CPU delta dictionary for `scanAllProcesses()` so calling both `scanListeners()` and `scanAllProcesses()` in the same refresh cycle never skews `dt` to near-zero.
  - Gate `scanAllProcesses()` in `RuntimeStore.refreshNow()` on `isConsoleWindowOpen` (and include `isConsoleWindowOpen` alongside `isPopoverOpen` when choosing `openPollInterval` vs `closedPollInterval`), so closed-window background polling continues scanning only TCP listeners every 15s.
- **Rationale**: Enumerating ~500 macOS PIDs takes <5ms while the console window is visible, and restricting `PROC_PIDFDVNODEPATHINFO` to the single selected PID avoids scanning thousands of file descriptors across every background process.
- **Alternatives considered**:
  - *Shelling out to `/bin/ps` and `/usr/sbin/lsof`*: Much slower (50–200ms per poll), spawns child processes repeatedly, and fails to reuse the existing `CProcSupport` `libproc` foundation.

### 3. Multi-Source `ProcessLogService` Architecture
- **Choice**:
  ```text
  ConsoleTarget (.hostProcess(pid) | .container(id, project, service))
                          |
                          v
                 ProcessLogService (Actor)
          +---------------+---------------+---------------+
          |               |               |               |
          v               v               v               v
   UnifiedLogStream  FileLogTailer  ProcessSupervisor  DockerLogs
   (/usr/bin/log     (FD 1/2 & open  (in-app pipe      (docker logs
    show + stream     *.log files)    stdout/stderr)    --tail -f)
    --style ndjson)
          \               |               /               /
           +--------------+--------------+---------------+
                          v
          LogEntry Ring Buffer (capacity: 5,000, ANSI-stripped)
  ```
  - **`LogEntry` & `ANSISanitizer`**: Each entry carries a monotonic `sequence: UInt64` ID, `timestamp: Date`, `source: LogSourceKind` (`.unifiedLog`, `.file(path: String)`, `.supervised`, `.docker`), `severity: LogSeverity` (`.debug`, `.info`, `.notice`, `.error`, `.fault`), optional `subsystem` / `category`, and ANSI-sanitized `message` (stripping CSI `\u001B\[[0-9;?]*[ -/]*[@-~]` and OSC sequences).
  - **Unified Log Streamer (`UnifiedLogStreaming` protocol + `SystemUnifiedLogStreamer`)**:
    - Backfills recent entries with `/usr/bin/log show --predicate "processID == <pid>" --last 2m --info --debug --style ndjson` and live-streams with `/usr/bin/log stream --predicate "processID == <pid>" --level debug --style ndjson`.
    - `UnifiedLogNDJSONParser` decodes Apple's NDJSON objects (`timestamp`, `messageType`, `subsystem`, `category`, `eventMessage`), ignoring non-JSON status headers (`Filtering the log data...`). If `/usr/bin/log` exits with an error (e.g., restricted environment), it records a clean `sourceStatus` note rather than throwing an unhandled error.
  - **Disk File Tailer (`FileLogTailing` protocol + `DiskFileLogTailer`)**:
    - Deduplicates readable regular file paths discovered from `FD 1`, `FD 2`, and open `.log` descriptors (`FileManager.default.isReadableFile(atPath:)`).
    - Reads up to the trailing 64 KB (last 400 lines) immediately, then polls/watches file growth every 250ms while active, resetting offset safely if the log file is truncated/rotated.
  - **Supervised & Container Streams**:
    - Increase `SupervisedProcess.defaultLogCapacity` from `500` to `2_000`. When the selected PID matches an active `SupervisedProcess` (or a port's supervised process), `ProcessLogService` seeds buffered lines and subscribes to incremental `ProcessSupervisor` updates.
    - Add `streamLogs(executable:arguments:)` on `DockerCLIRunning` (with a default empty stream extension for existing mocks) invoking `docker logs --tail 400 -f <containerID>` merging both `stdout` and `stderr` pipes so container logs stream live.
  - **External TTY Banner & Supervised Handoff**:
    - When `inspectOpenFiles(pid:)` shows `FD 1` or `FD 2` pointing to `/dev/ttys*` (and the process is not supervised by `DevBar`), `ProcessLogSessionSnapshot` exposes `attachedTTYPath: String?` and optional `relaunchCandidate: ListeningPort?` / `(command: String, workingDirectory: String)?` so the console renders an informational banner with a one-click **Relaunch Supervised** button alongside live Unified Logs.
- **Rationale**: Every macOS process gets immediate best-effort visibility (Unified Logging works for system apps, GUI apps, and Apple daemons; file tailing catches background workers/services; supervised & Docker streams catch dev workloads), while transparently explaining macOS's cross-TTY kernel boundary.
- **Alternatives considered**:
  - *Apple `OSLogStore(scope: .currentProcessIdentifier)` framework*: `OSLogStore` in Swift only reliably supports `.currentProcessIdentifier` without special private entitlements and lacks a live streaming API, whereas `/usr/bin/log stream --style ndjson` supports live machine-wide PID predicates in non-sandboxed macOS apps.

### 4. Split-View Console UI & Menu Bar Deep-Linking
- **Choice**:
  - Build `ProcessConsoleWindowView` with `NavigationSplitView`:
    - **Sidebar**: Scope segmented control (`All`, `User`, `Ports & Docker`), search bar, sort menu (`CPU`, `Memory`, `Name`, `PID`), and unified list of `SystemProcess` rows + active `ComposeServiceInstance` container rows.
    - **Detail Console**: Process metadata bar (PID, UID/owner label, CPU/Memory, command line, working directory quick-open buttons, active source badges, `Relaunch Supervised` / `Terminate` buttons), optional External TTY notice banner, filter toolbar (text search, source picker, severity picker, `Pause`/`Resume` auto-scroll toggle, `Copy`, `Clear`), and a monospaced `ScrollViewReader` + `LazyVStack` log stream keyed by `entry.sequence`.
  - Update `MenuBarPopoverView` to add a **Console** button in the header and show a **Logs** button on *every* host port row and running/stopped Compose service/stack row that calls `store.openConsole(for: target)` to focus the main window on that target.
- **Rationale**: Makes log inspection the centerpiece of the full macOS app while turning the menu bar popover into a fast launcher into any process's logs.

## Risks / Trade-offs

- **[High-frequency chatter from noisy processes or `log stream`]** -> Batch incoming log lines in `ProcessLogService` over a short 75ms flush window before publishing snapshots to `@MainActor RuntimeStore`, and cap retention at 5,000 `LogEntry` items per session so SwiftUI never stalls on rapid bursts.
- **[Child `/usr/bin/log stream` or `docker logs -f` processes leaking on selection change or quit]** -> Tie each active stream to structured Swift `Task` cancellation and `continuation.onTermination` handlers that immediately `SIGTERM` the underlying `Process` whenever the user switches processes, closes the console window, or quits `DevBar`.
- **[System processes owned by `root` returning `EPERM` on `PROC_PIDLISTFDS` or `KERN_PROCARGS2`]** -> Treat FD and cmdline inspection failures as empty/optional metadata while still listing the PID via `PROC_PIDTBSDINFO` and streaming its Unified Logs via `/usr/bin/log`.
