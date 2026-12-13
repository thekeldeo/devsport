# Proposal

## Why

DevBar is currently live-only and ephemeral: when a local server stops it disappears, multi-process setups cannot be saved or launched together like `mprocs`, and Docker containers/proxies clutter the menu bar popover by default. Adding saved projects, automatic port history, and default-off Docker filtering turns DevBar into a persistent local dev workspace launcher and process history manager.

## What Changes

- **Saved Projects (`mprocs`-style)**: Add in-app saved projects persisted locally, where each project owns a named list of process definitions (`name`, `command`, `workingDirectory`, optional `port`) across one or multiple folders. Support creating projects from live folder groups or individual items or manually, editing/deleting projects, project-level `Start All` / `Stop All`, per-process `Start` / `Stop` / `Restart` / `Logs` via `ProcessSupervisor`, and optional `mprocs.yaml` import/export.
- **Auto-Recorded Port History (Unified View)**: Automatically record every newly discovered non-`systemNoise` listening port into persistent history, deduplicated by normalized `(workingDirectory, command, port)` with `lastSeenAt` updates and `isDocker` tagging. Display Saved Projects first in the popover, followed by a unified History section (live running items merged with stopped history items, running sorted first then by `lastSeenAt` descending; items already owned by a Saved Project are not duplicated in History).
- **Runtime Filtering (Docker Filtered Out by Default)**: Add persisted filter controls in the Menu Bar popover (`Show Docker` OFF by default, `Running only` OFF by default). When `Show Docker` is OFF, hide `ComposeStack` rows, `ListeningPort` items with `source == .composeService`, `.compose` groups, container runtime proxy host ports (`PortClassifier.isContainerRuntimeProxy`), and history items tagged `isDocker == true`.

## Capabilities

### New Capabilities
- `saved-projects`: In-app `mprocs`-style saved project management, batch and individual process supervision, live process matching, and optional `mprocs.yaml` import/export.
- `port-history`: Automatic port discovery history persistence, deduplication, unified live+stopped display below saved projects, and relaunch/promote/remove actions.
- `runtime-filters`: Persisted popover filter controls with Docker items hidden by default and optional running-only filtering.

### Modified Capabilities

## Impact

- `Sources/DevBarCore/Models/` (new `SavedProjectModels.swift`, updates to `AppPreferences` in `DomainModels.swift` and `RuntimeGroupModels.swift`)
- `Sources/DevBarCore/Persistence/` (backward-compatible `PreferencesStore` decoding, new `MprocsConfigCodec.swift`)
- `Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift` (`PortClassifier.isDockerPort`)
- `Sources/DevBarCore/Runtime/ProcessSupervisor.swift` (targeted stop/supervision helpers for saved project processes)
- `Sources/DevBarCore/Store/RuntimeStore.swift` (history recording/pruning, saved project lifecycle/supervision, unified & filtered popover projections)
- `Sources/DevBarApp/Views/MenuBarPopoverView.swift` (filter chips bar, Saved Projects section first, unified History section, project creation/editing & import/export UI)
- `Tests/DevBarCoreTests/` (unit and integration tests for models, preferences backward compatibility, `MprocsConfigCodec`, history deduplication/pruning, Docker default filtering, and saved project supervision)
- Zero external SwiftPM dependencies added.
