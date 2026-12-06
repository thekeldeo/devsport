# Tasks

## 1. App Scaffold & Shared Domain Models

- [ ] 1.1 Create the macOS 14+ Swift Package / Xcode app structure (`DevBarCore` library + `DevBarApp` executable with `LSUIElement` accessory configuration, `MenuBarExtra` `.window` scene, and `Settings` scene) and verify `swift build` succeeds without errors
- [ ] 1.2 Define core domain models (`WorkspaceRepo`, `WorktreeEntry`, `ListeningPort`, `PortTier`, `ComposeStack`, `SupervisedProcess`, `AppPreferences`) and persistence store (`UserDefaults` / JSON config) with unit tests verifying serialization and tier ordering via `swift test`

## 2. Workspace, Git Worktree & Compose Manifest Index (`workspace-repo-index`)

- [ ] 2.1 Implement workspace folder scanner and `git worktree list --porcelain` parser (handling normal branches and detached `HEAD` SHAs) plus Compose manifest detection (`compose.yaml`, `compose.yml`, `docker-compose.yaml`, `docker-compose.yml`), and verify with unit tests against temporary Git repositories and linked worktrees
- [ ] 2.2 Add `FSEvents` directory watcher with debounced incremental re-indexing for configured workspace roots and dynamic lookup for live process `cwd` paths outside watched roots, and verify tests cover repo addition, deletion, and unwatched path attribution

## 3. Host Port Probe, Process Tree & Supervisor (`host-port-supervisor`)

- [ ] 3.1 Implement C `<libproc.h>` wrapper in Swift (`PortProbe`) to enumerate listening TCP sockets, PIDs, process names, `cwd`, CPU%, and resident memory (`proc_pid_rusage`), and verify with a test spawning a local ephemeral TCP listener and confirming its port, PID, and `cwd` are detected
- [ ] 3.2 Implement parent PID (`ppid`) boundary walk (`KERN_PROCARGS2` / `proc_bsdinfo`), 3-tier port classifier (Workspace-owned, Unattached dev, System/App noise), and custom per-workspace command overrides, and verify unit tests classify known dev binaries vs macOS daemons (`ControlCenter`) and extract root commands from parent-child trees
- [ ] 3.3 Implement process-group termination (`SIGTERM` -> 3s grace -> `SIGKILL` fallback with remaining socket-PID check) and login-shell supervised relaunch (`$SHELL -lic` in `setpgid` process group with a 500-line circular log buffer), and verify automated tests cover clean tree exit, forced escalation on `SIGTERM`-ignoring processes, and 500-line ring-buffer truncation
- [ ] 3.4 Wire adaptive polling coordinator into `@Observable` `RuntimeStore` (2s cadence when popover is open, 15s when closed) and verify timer state transitions in unit tests

## 4. Docker Compose Sync & Lifecycle Control (`compose-stack-control`)

- [ ] 4.1 Implement `docker` CLI resolver (login `PATH` + `/opt/homebrew/bin`, `/usr/local/bin`, `~/.orbstack/bin`) and `docker ps` + Compose label parser (`com.docker.compose.project`, `working_dir`, `config_files`) that correlates VM-proxied host ports with `RepoIndex` workspaces, and verify parser unit tests with recorded Docker Desktop / OrbStack JSON fixtures
- [ ] 4.2 Implement persistent `docker events --format '{{json .}}'` listener with graceful daemon-offline state handling and stack-level `Start` (`up -d`), `Stop` (`stop`), and `Restart` (`restart`) actions, and verify state transitions and command construction with mock CLI runner tests

## 5. Menu Bar Popover, Tool Handoff & Settings UI (`menubar-runtime-ui`)

- [ ] 5.1 Implement external tool detector and launcher (`IDE` and `Terminal` discovery in `/Applications` + `NSWorkspace` / AppleScript/CLI open at workspace directory), and verify unit tests resolve installed app bundles and command arguments
- [ ] 5.2 Build the SwiftUI `MenuBarExtra` popover view with Tier 1 repo/branch groups (host ports + CPU/RAM + Kill/Restart/Logs + Compose stack controls + IDE/Terminal buttons), Tier 2 unattached dev section, collapsible Tier 3 noise section, and inline 500-line live log sheet, and verify SwiftUI previews and `swift build` compile cleanly
- [ ] 5.3 Build the native `Settings` window (watched workspace roots picker, default IDE & Terminal selectors, per-workspace restart command overrides, and `SMAppService` Launch at Login toggle) and verify preference edits immediately update `RuntimeStore`

## 6. End-to-End Integration Verification

- [ ] 6.1 Run `swift test` and launch the built `DevBar` app bundle to verify live port grouping, supervised restart + log viewing, Compose stack toggling (or graceful offline fallback), and idle CPU usage while the popover is closed
