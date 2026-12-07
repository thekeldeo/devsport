# Design

## Context

See `proposal.md` for motivation and `specs/*/spec.md` for behavioral requirements.

DevBar is a Swift 6 macOS 14+ application (`DevBarCore` + `DevBarApp`) with zero external SwiftPM dependencies. Currently:
- `RuntimeStore` (`@Observable @MainActor`) polls `PortProbe` + `ProcessTreeResolver` and integrates `DockerComposeService` snapshots.
- `ProcessSupervisor` (actor) spawns, terminates, and streams logs for shell commands via `-lic`, keyed by `(normalizedCwd, port)`.
- `PreferencesStore` persists `AppPreferences` as JSON in `UserDefaults` (or a JSON file in tests).
- `PortClassifier.isContainerRuntimeProxy(_:)` already detects container proxy binaries (`com.docker.backend`, `vpnkit-bridge`, `docker-proxy`, `orbstack`, `limactl`, `gvproxy`, `rootlesskit`).
- `MenuBarPopoverView` renders `layout.projects` (live folder groups) followed by `layout.other` (App/Compose groups), with no persistence of stopped ports or saved multi-process projects.

## Goals / Non-Goals

**Goals:**
- Introduce first-class `SavedProject` and `PortHistoryItem` models persisted in `AppPreferences` with full backward compatibility for existing preference payloads.
- Automatically record non-`systemNoise` listening ports into deduplicated, bounded history on every refresh.
- Supervise saved project processes (`Start All`, `Stop All`, per-process `Start`/`Stop`/`Restart`/`Logs`) using `ProcessSupervisor` and match externally running processes by normalized working directory + port/command.
- Provide zero-dependency `mprocs.yaml` import/export (`MprocsConfigCodec`).
- Filter out Docker items (`ComposeStack`, `.composeService` ports, `.compose` groups, container runtime proxies, and Docker-tagged history) by default in the menu bar popover, with persisted filter toggles.

**Non-Goals:**
- Full `mprocs` TUI terminal emulation, custom keybindings, or scrollback configuration (only `procs.<name>.{shell, cmd, cwd}` are imported/exported).
- Changing `ProcessConsoleWindowView` process inventory scoping (the Console window continues to show all processes/containers according to its own `ConsoleProcessScope`).
- Adding external SwiftPM YAML or database dependencies.

## Decisions

### 1. Data Models & Persistence (`Sources/DevBarCore/Models/SavedProjectModels.swift`, `DomainModels.swift`)
- **Decision**: Store `savedProjects: [SavedProject]`, `portHistory: [PortHistoryItem]`, `showDockerItems: Bool = false`, and `showRunningOnly: Bool = false` directly inside `AppPreferences` with `decodeIfPresent` defaults in `init(from decoder:)`.
- **Rationale**: Reuses the existing atomic `PreferencesStore` (UserDefaults / JSON file) and `RuntimeStore.updatePreferences` pipeline without introducing a second persistence store.
- **Models**:
  - `SavedProject`: `id: UUID`, `name: String`, `processes: [SavedProjectProcess]`, `createdAt: Date`, `updatedAt: Date`.
  - `SavedProjectProcess`: `id: UUID`, `name: String`, `command: String`, `workingDirectory: String` (canonicalized), `port: UInt16?`.
  - `PortHistoryItem`: `id: String` (canonical deduplication key from normalized `workingDirectory`, normalized `command`, and `port`), `port: UInt16`, `processName: String`, `command: String?`, `workingDirectory: String?`, `isDocker: Bool`, `firstSeenAt: Date`, `lastSeenAt: Date`.
- **History Bounding**: Cap `portHistory` at 200 items, pruning entries with the oldest `lastSeenAt` when exceeded, to keep `UserDefaults` payloads fast and bounded.
- **Alternatives Considered**: Separate SQLite database — rejected to avoid extra storage lifecycle and migration complexity for ~200 small JSON records.

### 2. Docker Classification & Default-Off Filtering (`ProcessTreeAndClassifier.swift`, `RuntimeStore.swift`)
- **Decision**: Add `PortClassifier.isDockerPort(_ port: ListeningPort) -> Bool` returning `true` when `port.source == .composeService` or `port.processName` / `port.executablePath` matches `containerProxyMarkers`.
- **Rationale**: Currently Docker ports appear both as `.composeService` ports and as host-side VM proxy ports (`com.docker.backend`, `orbstack`, etc.) when Compose attribution doesn't suppress them. Checking both layers ensures "Docker hidden by default" (`showDockerItems == false`) leaves zero Docker noise in the popover.
- **Scope**: When `showDockerItems == false`, filter out `ComposeStack` rows, `isDockerPort` listening ports, `.compose` groups, and `PortHistoryItem` entries with `isDocker == true`.

### 3. Unified History Recording & Live-Matching Projections (`RuntimeStore.swift`)
- **Decision**: On each `refreshNow()`, record every `allCombinedPorts` entry where `port.tier != .systemNoise` into `portHistory` (debouncing disk writes so `preferencesStore.save` only runs when history actually adds a new item or updates metadata/timestamps meaningfully, or throttled).
- **Live Matching**:
  - A `SavedProjectProcess` matches a live `ListeningPort` if normalized `workingDirectory` matches (`port.workspaceID ?? port.rootWorkingDirectory ?? port.workingDirectory`) AND either (`expectedPort == port.port`) OR (commands match after trimming). It also matches any active `SupervisedProcess` with matching `(workspacePath, command/port)`.
  - A `PortHistoryItem` matches a live `ListeningPort` by the same `(workingDirectory, command, port)` key.
- **Display Order in Popover**:
  1. **Saved Projects** section first (always rendered when `savedProjects` is non-empty, respecting `searchQuery` and `groupExpansionOverrides` via `RuntimeGroupID(rawValue: "saved:\(project.id.uuidString)")`).
  2. **History** section second: unified list of live `ListeningPort` items (not already matched by a Saved Project) merged with stopped `PortHistoryItem` entries (not already matched by a Saved Project or live item). Live items sort first, then stopped items; within each, sort by `lastSeenAt` descending.
  - When `showDockerItems == true` and live `ComposeStack` items exist outside Saved Projects, include them in the popover's Docker/Compose section or unified view so toggling `Show Docker` surfaces Compose controls cleanly.

### 4. Process Supervision Enhancements (`ProcessSupervisor.swift`, `RuntimeStore.swift`)
- **Decision**: Reuse `ProcessSupervisor.launchSupervised(command:workingDirectory:port:)` for starting saved project processes and relaunching stopped history items, and add `terminateSupervised(id:)` / `stopAll` helpers for targeted shutdown.
- **Rationale**: `ProcessSupervisor` already handles login-shell execution (`-lic`), process-group PGID tracking, log ring buffering, and graceful `SIGTERM` -> `SIGKILL` escalation.

### 5. Zero-Dependency `mprocs.yaml` Codec (`Sources/DevBarCore/Persistence/MprocsConfigCodec.swift`)
- **Decision**: Implement a focused line-based YAML parser/serializer supporting `procs:` with `shell: <str>`, `cmd: [arg1, arg2]` (inline or block list), and `cwd: <path>` (resolving relative `cwd` against the YAML file's parent directory).
- **Rationale**: Avoids adding a third-party `Yams` dependency while handling the standard `mprocs.yaml` process fields reliably.

### 6. Menu Bar Popover UI (`Sources/DevBarApp/Views/MenuBarPopoverView.swift`)
- **Decision**: Add a compact filter bar beneath `searchField` with toggle chips (`Docker` off by default, `Running only` off by default) and a `+ Project` menu (`New Project...`, `Import mprocs.yaml...`).
- Render Saved Project cards with collapse/expand chevron, `Start All` / `Stop All`, `...` menu (`Edit`, `Export mprocs.yaml...`, `Delete`), and per-process rows (`Start` / `Stop` / `Restart` / `Logs`).
- Render History rows below Saved Projects with status dot (green/cyan live, gray stopped), port, process/command/folder, `Run` (when stopped) or `Logs`/`Restart`/`Stop` (when live), `+ Save` (add to existing or new project), and remove.

## Risks / Trade-offs

- **Command matching drift across child processes**: A command like `npm run dev` may spawn `node` or `next-server` whose `rootCommand` matches, or differ slightly if wrapped. → Mitigation: `ProcessTreeResolver` already resolves `rootCommand` and `rootWorkingDirectory`; match primarily on `(normalizedWorkingDirectory, port)` when `port` is known, falling back to normalized `(workingDirectory, command)`.
- **Minimal YAML parser limitations**: Custom `mprocs.yaml` files with YAML anchors, comments in unexpected places, or nested env/keybinding blocks could confuse a naive parser. → Mitigation: Strip comments, parse only the `procs:` block's known keys (`shell`, `cmd`, `cwd`), ignore unknown keys gracefully, and cover edge cases with unit tests.
- **Frequent `UserDefaults` writes during polling**: Updating `lastSeenAt` every 2 seconds for steady-state ports would write preferences unnecessarily. → Mitigation: Only persist `portHistory` when a new item is added or when `lastSeenAt` has aged by >= 60 seconds (or on app stop/history mutation), keeping steady-state polling zero-write.
