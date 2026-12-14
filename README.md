# Porthole — Localhost Port & Log Console for macOS

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-0A84FF?style=flat-square&logo=apple&logoColor=white)](https://github.com/thekeldeo/porthole/releases)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![MIT License](https://img.shields.io/badge/License-MIT-22C55E?style=flat-square)](LICENSE)
[![Latest Release](https://img.shields.io/github/v/release/thekeldeo/porthole?style=flat-square&label=Latest%20Release)](https://github.com/thekeldeo/porthole/releases)
[![Homebrew](https://img.shields.io/badge/Homebrew-thekeldeo%2Ftap%2Fporthole-FBB040?style=flat-square&logo=homebrew&logoColor=white)](packaging/homebrew/Casks/porthole.rb)

**Mission control for localhost on macOS.** Porthole is a native Swift 6 menu bar utility and live log console (~4.4 MB DMG, zero Electron) that groups listening ports by Git worktree, auto-detects 25+ local and Docker/OrbStack databases, formats JSON/SQL/stack traces inline, exports clean Markdown context to AI coding agents, and saves running servers into 1-click `mprocs.yaml` stacks.

100% local · Zero telemetry · No `sudo` or Full Disk Access · [porthole.app](https://porthole.app) · [Releases](https://github.com/thekeldeo/porthole/releases)

![Porthole demo — menu bar worktree ports, live console logs, and AI export](docs/media/demo-v0.1.0.gif)

## Installation

### Homebrew (recommended)

For current staged pre-notarization releases (avoids macOS Gatekeeper quarantine on first launch):

```bash
brew install --cask --no-quarantine thekeldeo/tap/porthole
```

Once Apple Developer ID notarization is enabled on releases (and after graduating to official `homebrew/homebrew-cask`), standard installation works without `--no-quarantine`:

```bash
brew install --cask thekeldeo/tap/porthole
```

### Direct DMG Download

1. Download the latest `Porthole.dmg` from [GitHub Releases](https://github.com/thekeldeo/porthole/releases/latest) (checksums in `SHA256SUMS.txt`).
2. Drag **Porthole.app** into **Applications**.
3. If macOS Gatekeeper warns on an ad-hoc / pre-notarized build, right-click **Porthole.app** → **Open**, or run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Porthole.app
   ```
4. Prefer compiling locally? [Build from source](#build-test-and-run) in one command.

## Screenshots

| Menu bar & Git worktrees | Databases tab (25+ engines) |
| --- | --- |
| ![Menu bar grouped by Git worktree](docs/media/shot-menubar-worktrees.png) | ![Databases tab showing Postgres and Redis](docs/media/shot-databases-tab.png) |

| Live Console Logs | Notes & AI Export |
| --- | --- |
| ![Porthole Console streaming live logs](docs/media/shot-console-live-logs.png) | ![Notes editor and Copy for AI bundle](docs/media/shot-notes-ai-export.png) |

**Saved Projects & Docker Compose**

![Saved Projects and Docker Compose stacks](docs/media/shot-saved-projects-docker.png)

## Save a process from an active port

1. In the Porthole menu bar, find your server under **Dev** and click **Logs** to open it in **Porthole Console**. If the console is already open, search its process list by port number.
2. Right-click the live process in the console sidebar and choose **Create Project from Selection...**. Select multiple live processes first if you want to save them together.
3. Review the project name and each process's prefilled command, working directory, and port. For example, a Vite server on port 5173 can become a saved process with `npm run dev` as its launch command. Fill in any missing details, then click **Save**.

To save the process in an existing project, use **Add to Project** from the same menu. Saved projects are available in the console and in the menu bar's **Dev** tab. You can start, stop, or restart individual saved processes, or start and stop the whole project together.

## Features

- **Local ports and Git worktrees.** See listening TCP ports grouped by repository, Git worktree or branch, or project folder. Open the associated folder in your editor, Terminal, or Finder, and stop or restart local servers from the menu bar.
- **Docker Compose & 25+ databases.** Inspect Compose stacks and their services, browse auto-detected host, Docker, and OrbStack databases (`PostgreSQL`, `MySQL`, `MariaDB`, `Redis`, `Valkey`, `MongoDB`, `ClickHouse`, `Qdrant`, `Meilisearch`, `DuckDB`, and more) in the **DB** tab, and stream container logs in the console.
- **Process console & resource sorting.** Find running macOS processes by PID, name, command, path, or port. Filter the sidebar and sort by CPU, memory, name, or PID to spot forgotten background servers. The menu bar stays active when the console window is closed.
- **Live logs.** Read output from supervised processes, Docker containers, readable log files, and macOS Unified Logging. Filter by text, severity, or source, pause auto-scroll, and copy entries.
- **Inline formatting & Copy for AI.** Expand and highlight JSON, SQL, Prisma/TypeORM/Mongoose/Sequelize queries, and stack traces inline. Use **Copy for AI** or **Export to AI…** to copy clean Markdown context or open it directly in Claude Code, Codex, Gemini CLI, or OpenCode.
- **Reusable projects (`mprocs.yaml`).** Create a project from scratch or from live processes, edit launch commands and ports in the project editor, and import or export `mprocs.yaml` configs for 1-click **Start All** stacks.
- **Settings.** Choose watched workspace folders, set your preferred IDE and terminal, toggle optional Porthole attribution on exported files, and start Porthole at login.

### Privacy & permissions

Porthole runs 100% locally with zero telemetry or outbound network requests. It inspects user-owned listening TCP sockets, working directories, command lines, and CPU/RAM using standard macOS `libproc` (`proc_pidinfo`) and `sysctl` APIs—requiring **no `sudo`**, **no kernel extensions**, and **no Full Disk Access**. AppleEvents permission is requested only if you launch commands in `Terminal` or `iTerm2` via **Open in Terminal** or **Export to AI…**.

### Notes editor

Open **Notes** and paste with **Cmd+V**. Notes uses one autosaved text editor. In Logs, select lines and press **Cmd+Shift+N** to append their messages after a blank line. Switching processes and clearing Logs leave Notes intact.

Previously saved notes appear together in order. Open **More** for export and saved details. Choose **Clear All** and confirm to erase the editor and its saved details. This leaves Logs intact and cannot be undone.

Use **Cmd+F** to find text, **Cmd+Z** to undo, and **Cmd+Shift+Z** to redo. Click the arrow by a line number or press **Cmd+Option+[** to collapse a block and **Cmd+Option+]** to expand it. **Cmd+A** then **Cmd+C** copies the source including folded text.

Paste this sample as a single document to try JSON, SQL, Mongoose, Prisma, Sequelize, TypeORM and a stack trace together.

```text
{"data": [
  {"id": 1},
  {"id": 2}
]}
SELECT * FROM (SELECT id FROM users)
WHERE id = 2;
User.find({ age: { $gt: 18 } }).populate("team")
prisma.user.findMany({ where: { active: true } })
User.findAll({ where: { active: true } })
repo.findBy({ active: true })
TypeError: invalid id
    at read (api.js:12:3)
    at main (app.js:3:1)
```

Recognition is local and never executes a query. Highlighting follows the visible lines after typing pauses. Incomplete syntax, unfamiliar query methods and very long lines may remain plain text. Recognition considers a window of up to 65,536 UTF-16 units.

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

# Build the macOS app bundle (ad-hoc by default, or Developer ID when APPLE_DEVELOPER_IDENTITY is set)
./scripts/bundle-app.sh release

# Package and optionally notarize DMG release artifacts
./scripts/package-dmg.sh

# Launch Porthole
open build/Porthole.app
```

For local demo testing and media capture:

```bash
./scripts/demo-sandbox.sh start
# Capture raw video & 5 screenshots into docs/media/, then:
./scripts/encode-demo.sh <raw-recording.mov> 0.1.0
./scripts/verify-launch-media.sh --sync-website
./scripts/demo-sandbox.sh stop
```

See [BRAND.md](BRAND.md) for brand identity, typography, and icon guidelines, and [LICENSE](LICENSE) for MIT licensing details.
