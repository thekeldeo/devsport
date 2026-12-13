# Proposal

## Why

Processes started via `./*.sh` wrapper scripts (such as `./local-minio/start-minio.sh` or `./run-local.sh rest-api`) lose their Saved Project attachment and can misclassify into the `Other` tab after quitting and reopening DevBar, because `ProcessTreeResolver` stops before script-file shells and in-memory `ProcessSupervisor` state is cleared on exit. Separately, local database ports (both host database servers and Docker database containers) are currently mixed across the `Dev` and `Docker` tabs, making it difficult to inspect all active databases at a glance.

## What Changes

- **Shell-Script Process Tree Resolution**: Update `ProcessTreeResolver` so script-file shells (`sh`, `bash`, `zsh` executing `./*.sh` scripts) are preserved in the resolved root command instead of stopping at the leaf child binary.
- **Saved Project Relaunch Re-attachment**: Improve `RuntimeStore` rematching on relaunch using ancestor command/PID matching (and optional lightweight persisted PID/PGID hints) so running `./*.sh` saved processes re-attach as Running rather than showing as Stopped.
- **Dev Classification for Saved & Script Processes**: Ensure processes matched to a Saved Project or launched via a workspace `.sh` script classify under `Dev` rather than `Other`.
- **Databases Tab**: Add a `Databases` (`DB`) tab to `RuntimeTab` across both the Menu Bar Popover and the Process Console Window sidebar to display all active database ports—including both host database processes (`postgres`, `mysqld`, `mariadbd`, `redis-server`, `valkey-server`, `mongod`, `clickhouse`, `minio`, etc.) and Docker database containers (detected by service/image name and well-known database ports).

## Capabilities

### New Capabilities
- `shell-script-process-reattach`: Preserves script-file shell root commands and re-attaches running `./*.sh` Saved Project processes across DevBar restarts.

### Modified Capabilities
- `runtime-category-tabs`: Expands navigation from three tabs (`Dev`, `Docker`, `Other`) to four tabs by adding `Databases` (`DB`) for host database processes and Docker database containers, and ensures Saved Project / workspace `.sh` processes remain in `Dev` instead of `Other`.

## Impact

- `Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift`
- `Sources/DevBarCore/Models/DomainModels.swift`
- `Sources/DevBarCore/Store/RuntimeStore.swift`
- `Sources/DevBarApp/Views/MenuBarPopoverView.swift`
- `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift`
- `Tests/DevBarCoreTests/`
