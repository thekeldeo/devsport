# Proposal

## Why

`DevBar` currently runs solely as a background menu bar utility (`LSUIElement = true`) whose log viewer is a cramped 300pt drawer limited to processes explicitly restarted inside `DevBar`. Turning `DevBar` into a full windowed macOS application centered on inspecting logs for **any arbitrary macOS process on the machine**—while keeping its lightweight menu bar companion—gives developers and power users a unified, searchable native console for system/app processes, local dev servers, and Docker containers alike.

## What Changes

- **Upgrade `DevBar` to a full macOS application alongside the menu bar item**:
  - Transition from menu-bar-only accessory mode (`LSUIElement = true`) to a standard macOS app (`LSUIElement = false` / `.regular` activation policy with Dock icon, `Cmd+Tab` app switcher, main menu bar commands, and Dock-reopen window handling) that opens a dedicated **Process Log Console** window while keeping the existing `MenuBarExtra` popover active when windows are closed.
- **Full machine-wide macOS process inventory**:
  - Extend `CProcSupport` and `DevBarCore` to enumerate all running macOS processes across the machine (not only TCP port listeners), capturing PID, PPID, PGID, UID (user vs system), process name, executable path, command line, working directory, CPU%, memory footprint, bound TCP ports, and open `stdout`/`stderr`/`.log` file descriptors.
- **Multi-source log inspection for any arbitrary macOS process**:
  - **macOS Unified Logging (`os_log`)**: Backfill recent entries and live-stream new entries for any selected PID via `/usr/bin/log` (`show` + `stream` in NDJSON format) with parsed timestamps, severity levels (`Default`, `Info`, `Debug`, `Error`, `Fault`), and subsystem/category metadata.
  - **Open File Descriptor Log Tailing**: Detect via `libproc` (`PROC_PIDFDVNODEPATHINFO`) when a process's `stdout`/`stderr` (`FD 1`/`FD 2`) or open write descriptors point to readable `.log` files on disk, reading recent lines and live-tailing appended output.
  - **Supervised Host & Docker Container Streams**: Stream in-memory/live `ProcessSupervisor` output (increasing ring buffer capacity for full-window viewing) and `docker logs -f` for Compose container services, while clearly surfacing external TTY attachment (`/dev/ttys*`) and offering a one-click **Relaunch Supervised** action when a user terminal process only writes to another terminal's TTY.
- **Primary Process & Log Console Window UI + Menu Bar Handoff**:
  - Add a resizable `NavigationSplitView` main window with a searchable/filterable process sidebar (`All Processes`, `User Processes`, `Listening Ports & Containers`) and a rich log console featuring source selector/badges, severity filtering, instant text search, smart auto-scroll pause/resume, ANSI escape stripping, copy/export, and process terminate/restart actions.
  - Add **Open Log Console** and per-row **Logs** deep-links in `MenuBarPopoverView` that focus the main macOS window directly on the target process.

## Capabilities

### New Capabilities
- `system-process-inventory`: Enumerates and refreshes all running macOS processes across the machine via Darwin `libproc`, resolving CPU/memory metrics, ownership, command lines, bound ports, and open `stdout`/`stderr`/log file descriptor targets.
- `process-log-streaming`: Aggregates historical backfill and live log streams for any selected macOS PID or container across macOS Unified Logging (`os_log`), open disk log file tailing, `ProcessSupervisor` pipes, and `docker logs`, including external TTY detection.
- `macos-log-console-window`: Provides the full macOS app window lifecycle (Dock icon, `Cmd+Tab`, reopen handling alongside `MenuBarExtra`), the split-view process browser and interactive log console UI, and deep-link navigation from the menu bar popover.

### Modified Capabilities
<!-- None in openspec/specs/ yet (prior changes have not been archived to main specs). -->

## Impact

- **`CProcSupport` (`Sources/CProcSupport`)**:
  - Add file-descriptor vnode inspection (`PROC_PIDLISTFDS` + `PROC_PIDFDVNODEPATHINFO`) to identify `FD 1`/`FD 2` paths (regular files vs `/dev/ttys*` vs `/dev/null`) and open `.log` files for any accessible PID.
- **`DevBarCore` (`Sources/DevBarCore`)**:
  - New `SystemProcess` & `ProcessFileDescriptorInfo` models and full-table process scanning on `PortProbe` / `ProcessInventoryService`.
  - New `ProcessLogService` actor and `LogEntry` / `LogSourceKind` / `LogSeverity` models orchestrating `/usr/bin/log` NDJSON streaming, disk file tailing, `ProcessSupervisor` streams, and `docker logs` streaming with bounded ring-buffer retention.
  - Extend `RuntimeStore` with process inventory state, selected process/log session state, and window navigation triggers.
- **`DevBarApp` & Bundle (`Sources/DevBarApp`, `Resources/Info.plist`)**:
  - Update `Info.plist` (`LSUIElement` -> `false`) and `DevBarApp.swift` (`Window` / main window scene + `AppDelegate` `.regular` activation & reopen handling) while keeping `MenuBarExtra` alive when the main window closes.
  - Add `ProcessConsoleWindowView` (sidebar + log viewer + inspector toolbar) and wire `MenuBarPopoverView` log buttons to open/focus the console window.
- **`DevBarCoreTests`**:
  - Unit tests for all-process enumeration and FD path classification, `/usr/bin/log` NDJSON parsing, live file tailing, multi-source log buffering/filtering, and `RuntimeStore` console selection state.
