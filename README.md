# Porthole

Porthole is a native macOS app and menu bar utility for local development. See which process owns a port, find the Git worktree or project it belongs to, open its live logs, and save a running process so you can launch it again later.

## Save a process from an active port

1. In the Porthole menu bar, find your server under **Dev** and click **Logs** to open it in **Porthole Console**. If the console is already open, search its process list by port number.
2. Right-click the live process in the console sidebar and choose **Create Project from Selection…**. Select multiple live processes first if you want to save them together.
3. Review the project name and each process's prefilled command, working directory, and port. For example, a Vite server on port 5173 can become a saved process with `npm run dev` as its launch command. Fill in any missing details, then click **Save**.

To save the process in an existing project, use **Add to Project** from the same menu. Saved projects are available in the console and in the menu bar's **Dev** tab. You can start, stop, or restart individual saved processes, or start and stop the whole project together.

## Features

- **Local ports and worktrees.** See listening TCP ports grouped by repository, Git worktree or branch, or project folder. Open the associated folder in your editor, Terminal, or Finder. Stop or restart a local server from the menu bar.
- **Docker Compose.** Inspect Compose stacks and their services, manage them from the menu bar, and open live container logs in the console.
- **Process console.** Find running macOS processes by PID, name, command, path, or port. Filter the process list and sort by CPU, memory, name, or PID. The menu bar stays available when the console window is closed.
- **Live logs.** Read output from processes launched by Porthole, Docker containers, readable log files, and macOS Unified Logging. Filter log entries by text, severity, or source, pause auto-scroll, and copy entries.
- **Log inspection and export.** Expand JSON and SQL in log entries and copy selected lines, errors, or raw messages. Use **Copy for AI** to share log context or open it with an installed Claude Code, Codex, Gemini CLI, or OpenCode.
- **Reusable projects.** Create a project from scratch or from live processes. Edit the saved launch commands, working directories, and ports in the project editor. Import or export project configurations as `mprocs.yaml`.
- **Settings.** Choose watched workspace folders, set your preferred editor and terminal, and start Porthole at login.

### Log capture

If a process is already writing to another terminal, use **Relaunch Supervised** to restart it under Porthole and capture its output. For supervised Node and npm commands, Porthole captures stdout and discards stderr. Run the command in a terminal to see stderr diagnostics, or redirect stderr into stdout with `2>&1` in the launch command to capture both in the same stream.

### Log timing and retention

The console retains the latest 5,000 entries for one target or 10,000 across multiple targets. A supervised process keeps 2,000 lines for replay. Pausing stops automatic scrolling while capture and eviction continue.

The process drawer follows the newest batch even after its 2,000-line buffer fills. Copy captures those retained lines in chronological order.

Porthole groups incoming updates over roughly 100 ms in the default console and 33 ms in the experimental paged view (launch with `PORTHOLE_LOG_VIEW=paged`). Source delivery and drawing add latency. Docker begins with up to 400 lines, and file logs start with up to 400 lines from the last 64 KiB. File changes use notifications with periodic checks for rotation or missed writes. Unified Logging requests the last two minutes before following live events.

## Build, test, and run

Requires macOS 14 or later and a Swift 6 toolchain.

```bash
# Run the full test suite
./scripts/run-tests.sh

# Build the macOS app bundle
./scripts/bundle-app.sh

# Launch Porthole
open build/Porthole.app
```

See [BRAND.md](BRAND.md) for brand identity, typography, and icon guidelines.
