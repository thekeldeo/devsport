# DevBar

Native SwiftUI macOS application and menu bar companion for inspecting live logs across any running macOS process, local development ports, Git worktrees, and Docker Compose stacks.

## Features

- **Full macOS Process Log Console Window + Menu Bar Companion**:
  - Runs as a standard macOS app (`LSUIElement = false`, Dock icon, `Cmd+Tab`, Dock-click reopen) centered on a resizable `NavigationSplitView` **DevBar Console** window while keeping the `MenuBarExtra` popover running even when all windows are closed.
  - Deep-link from the menu bar popover header (**Console**) or any port / Docker Compose service row (**Logs**) directly into that target's live console stream.
- **Machine-Wide `libproc` Process Inventory & Open FD Inspection**:
  - Enumerates all running macOS processes across the host (with scope filters for `All`, `User`, and `Ports & Docker`, free-text search by PID/name/command/path/port, and sorting by CPU, Memory, Name, or PID).
  - Inspects `FD 1`/`FD 2` and open file descriptors via `PROC_PIDLISTFDS` + `PROC_PIDFDVNODEPATHINFO` to classify regular files, `/dev/ttys*` terminal TTYs, `/dev/null`, and pipes/sockets, and discover readable `.log` files.
- **Multi-Source Live Log Streaming**:
  - **Node/npm stdout only**: Launch Node or npm under DevBar supervision to see stdout, including inherited build output. DevBar discards stderr for these launches, so run the command in a terminal to see stderr diagnostics. For external processes, only a separate readable stdout file can be tailed. Use **Relaunch Supervised** for terminal output. Shell redirection such as `2>&1` merges streams before capture.
  - **macOS Unified Logging (`os_log`)**: Backfills recent entries (`log show`) and live-streams NDJSON entries (`log stream`) for other selected host processes with parsed timestamps, severity levels (`Debug`, `Info`, `Default`, `Error`, `Fault`), and subsystem/category metadata.
  - **Open Disk `.log` File Tailing**: Reads trailing lines and live-tails newly appended or truncated/rotated log files attached to `stdout`/`stderr` or open `.log` descriptors.
  - **Supervised Host & Docker Container Streams**: Streams 2,000-line `ProcessSupervisor` output pipes and `docker logs --tail 400 -f` container output into a bounded 5,000-entry ANSI-stripped ring buffer, with severity/source/text filtering, pause/resume auto-scroll, copy, and clear controls.
  - **External TTY Detection & Supervised Relaunch**: Detects when an unsupervised process's `stdout`/`stderr` is attached to an external terminal (`/dev/ttys*`) and offers a one-click **Relaunch Supervised** banner alongside live Unified Logs.
- **Menu Bar Runtime Popover (`MenuBarExtra`)**:
  - Groups listening TCP ports and Docker Compose stacks by owning Git repository, worktree/branch, or project folder with one-click IDE, Terminal, Finder, and Compose controls.

## Build, Test & Package

```bash
# Run the full test suite
./scripts/run-tests.sh

# Build and sign the native macOS app bundle (outputs build/DevBar.app)
./scripts/bundle-app.sh

# Launch DevBar
open build/DevBar.app
```
