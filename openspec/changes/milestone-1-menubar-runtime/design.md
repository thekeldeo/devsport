# Design

## Context

`DevBar` starts from an empty repository targeting macOS 14+ (Sonoma or newer). See `proposal.md` for product motivation and Milestone 1 scope. On macOS, local dev observability has two platform-specific quirks that shape the architecture:
1. Containerized ports on Docker Desktop, OrbStack, and Colima are bound on the host by a Linux VM proxy process (`com.docker.backend`, `OrbStack Helper`, `limactl`), so host socket inspection alone cannot identify which repository owns `:5432`.
2. Dev servers (`pnpm run dev`, `npm run dev`, `cargo watch`) frequently bind ports in child/grandchild worker processes rather than the root command typed by the user, and rely on login-shell version managers (`mise`, `nvm`, `pyenv`, Homebrew) for `PATH`.

## Goals / Non-Goals

**Goals:**
- Maintain near-zero idle CPU (<0.5% average when the menu bar popover is closed) and ~20-40 MB memory overhead.
- Unify host processes and Docker Compose stacks under a single repository/worktree ownership model (`@Observable` Swift core) ready for Milestones 2 and 3.
- Ensure process termination stops full dev server trees cleanly without leaving orphaned wrapper processes, and restarts preserve user shell environments while capturing recent output.
- Work out of the box across Docker Desktop, OrbStack, and Colima without daemon-specific SDK lock-in.

**Non-Goals:**
- Mac App Store sandbox compliance (App Sandbox forbids inspecting arbitrary PIDs, signaling external processes, and unrestricted `git`/`docker` execution).
- Full multi-pane Manager Window UI (deferred to Milestone 2).
- Creating/deleting Git worktrees (Milestone 2) or parsing/injecting `.env` and macOS Keychain secrets (Milestone 3).
- Full terminal emulation (ANSI/PTY interactive shell); the in-app log buffer is read-only tail output with a one-click handoff to an external Terminal when interactivity is needed.

## Decisions

### 1. Native SwiftUI (`MenuBarExtra` `.window` + `Settings`) as a Non-Sandboxed App
- **Choice**: Build with Swift 6, SwiftUI `@Observable` state, `MenuBarExtra(..., style: .window)`, and a standard `Settings` scene, configured as an accessory/menu-bar app (`LSUIElement = true`) distributed outside the Mac App Store.
- **Rationale**: Gives instant popover rendering, native `ServiceManagement` (`SMAppService`) login-item registration, direct C interop with `<libproc.h>` and `CoreServices` (`FSEvents`), and minimal RAM compared to webview wrappers.
- **Alternatives considered**:
  - *Tauri / Electron*: Higher idle memory and requires bridging native macOS `libproc` APIs across IPC anyway.
  - *Sandboxed Mac App Store build*: Cannot inspect other user processes or signal arbitrary PIDs.

### 2. Architecture & Data Flow
```text
+-------------------------------------------------------------------+
|  MenuBarExtra (.window)                  Settings Scene           |
+---------------------------------+---------------------------------+
                                  |
                     @Observable RuntimeStore
                                  |
     +-------------------+--------+--------+-------------------+
     v                   v                 v                   v
+------------+   +---------------+   +------------+   +----------------+
| PortProbe  |   | RepoIndex     |   | DockerSync |   | Supervisor     |
| C libproc  |   | FSEvents +    |   | `docker    |   | `$SHELL -lic`  |
| sockets +  |   | git worktree  |   |  events` + |   | pgrp SIGTERM   |
| ppid walk  |   | list +        |   |  compose   |   | + 500-line     |
| (2s / 15s) |   | compose files |   |  labels    |   |   ring buffer  |
+------------+   +---------------+   +------------+   +----------------+
```

### 3. Native `libproc` Socket Inspection + Adaptive Polling Over `lsof`
- **Choice**: Enumerate user PIDs and open TCP `LISTEN` file descriptors in-process using Darwin's `<libproc.h>` (`proc_listpids`, `proc_pidinfo`, `proc_pidfdinfo` with `PROC_PIDFDSOCKETINFO`, `PROC_PIDVNODEPATHINFO`, and `proc_pid_rusage`), polling every **2 seconds** while the popover is visible and **15 seconds** while closed.
- **Rationale**: Spawning `lsof` + `ps` every few seconds incurs heavy fork/exec and kernel vnode lock overhead that triggers macOS battery warnings. In-process `libproc` syscalls complete in single-digit milliseconds with near-zero idle impact.
- **Alternatives considered**:
  - *Shelling out to `lsof -iTCP -sTCP:LISTEN`*: Simpler initially, high CPU overhead on continuous polling; kept only as a diagnostic fallback if a socket descriptor edge case occurs.

### 4. Parent PID (`ppid`) Walk & Process-Group Termination
- **Choice**: For each listening PID, walk `ppid` via `proc_bsdinfo` up to the boundary of an interactive shell (`zsh`, `bash`, `fish`), terminal emulator, IDE host, `launchd` (PID 1), or `DevBar` itself. Record the boundary child's PID, process group ID (`pgid`), `cwd`, and full `argv` (`KERN_PROCARGS2`) as the **root command** (allowing per-repo user override in Settings/popover). Termination sends `SIGTERM` to the process group (`killpg`), waits up to 3 seconds for port release/exit, and escalates to `SIGKILL`.
- **Rationale**: Prevents `npm`/`pnpm` wrappers from respawning killed child workers (`next-server`, `vite`) and ensures Restart replays `pnpm run dev` rather than an internal worker script.
- **Alternatives considered**:
  - *Killing/restarting the exact socket-owning PID*: Breaks multi-process dev runners and leaves orphaned wrapper processes.

### 5. Supervised Login-Shell Relaunch (`$SHELL -lic`) + Ring-Buffer Logs
- **Choice**: When restarting a host process, `Supervisor` terminates the existing process group, waits for port release, and spawns `$SHELL -lic "<root-command>"` in a dedicated process group (`setpgid`) with `cwd` set to the repo/worktree directory. `stdout` and `stderr` stream into a bounded 500-line circular buffer per supervised process, viewable inline in the popover, alongside an "Open in Terminal" fallback.
- **Rationale**: `-lic` loads user profile hooks (`mise`, `nvm`, `pyenv`, Homebrew `PATH`) so CLI tools resolve identically to terminal sessions, without popping terminal windows during routine restarts.
- **Alternatives considered**:
  - *Direct `exec` without login shell*: Fails whenever `node`/`python`/`go` lives in a version-manager shim directory.
  - *Terminal-only relaunch*: Disruptive window focus changes for quick restarts.

### 6. Event-Driven Docker Compose Sync & Label Attribution
- **Choice**: Resolve the `docker` CLI binary via user login `PATH` (and standard paths `/opt/homebrew/bin`, `/usr/local/bin`, `~/.orbstack/bin`). Run a persistent `docker events --format '{{json .}}'` stream to trigger debounced `docker ps` refreshes on container lifecycle changes, cross-referencing `com.docker.compose.project`, `com.docker.compose.project.working_dir`, and `com.docker.compose.project.config_files` labels with `RepoIndex` Compose manifests.
- **Rationale**: Works identically across Docker Desktop, OrbStack, and Colima without maintaining custom HTTP-over-Unix-socket clients for multiple socket locations, while keeping idle CPU at zero when no containers are changing.
- **Alternatives considered**:
  - *Polling `docker ps` every 2s*: Wastes CPU and wakes the container VM unnecessarily.

### 7. Hybrid Repo/Worktree Discovery & 3-Tier Noise Classification
- **Choice**: `RepoIndex` monitors user-configured workspace root directories (up to configurable depth, e.g., 3 levels) via `FSEvents`, running `git worktree list --porcelain` and scanning for `compose.yaml` / ` compose.yml` / `docker-compose.yml` / `docker-compose.yaml` when directories change, plus dynamically indexing any Git repo discovered via a live process `cwd`. Ports classify into:
  1. **Tier 1 (Workspace-owned)**: `cwd` or Compose `working_dir` matches an indexed repo/worktree.
  2. **Tier 2 (Unattached dev)**: Known dev runtimes/datastores (`node`, `bun`, `deno`, `python`, `ruby`, `go`, `java`, `rust`, `postgres`, `redis`, `mysqld`, `caddy`, `nginx`, `ngrok`, `cloudflared`) outside indexed repos.
  3. **Tier 3 (System/App noise, collapsed by default)**: macOS daemons (`ControlCenter`, `rapportd`) and desktop GUI apps (`Figma`, `Raycast`, `Spotify`, IDE IPC sockets).
- **Rationale**: Eliminates the clutter of 20+ macOS/IPC ports while ensuring dormant Compose stacks in known repos remain visible with a `[Start]` action.

## Risks / Trade-offs

- **[Slow or noisy `.zshrc` during `$SHELL -lic` relaunch]** -> Capture user's resolved login `PATH` once on startup/refresh and allow non-interactive `-lc` execution when `PATH` already resolves, with timeout diagnostics surfaced in the 500-line log viewer.
- **[`KERN_PROCARGS2` permission restrictions on processes owned by other UIDs (e.g., `_postgres`)]** -> Gracefully degrade when `proc_pidinfo` lacks permission for another UID: display port and binary name as read-only/non-restartable rather than failing the scan.
- **[Process ignores `pgid` or spawns detached daemons]** -> Verify the target TCP port actually closes after `SIGTERM`/`SIGKILL`; if a detached child still holds the port after 3s, signal the remaining socket-owning PID directly.
- **[Docker daemon stopped or not installed]** -> Treat missing/stopped Docker runtime as a non-error degraded state in `DockerSync` (still showing static Compose manifests as unavailable/daemon-offline without retry storms).
