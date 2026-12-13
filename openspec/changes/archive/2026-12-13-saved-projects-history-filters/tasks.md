# Tasks

## 1. Core Models & Preferences Persistence

- [x] 1.1 Create `Sources/DevBarCore/Models/SavedProjectModels.swift` defining `SavedProject`, `SavedProjectProcess`, `PortHistoryItem` (including canonical deduplication key helper), and `RuntimeFilterState`, and verify `swift build` succeeds.
- [x] 1.2 Extend `AppPreferences` in `Sources/DevBarCore/Models/DomainModels.swift` with `savedProjects`, `portHistory`, `showDockerItems` (default `false`), and `showRunningOnly` (default `false`) using `decodeIfPresent` backward-compatible decoding, and add unit tests in `Tests/DevBarCoreTests/DomainModelsTests.swift` verifying legacy JSON decoding and round-trip persistence.

## 2. mprocs.yaml Import/Export Codec

- [x] 2.1 Implement `MprocsConfigCodec` in `Sources/DevBarCore/Persistence/MprocsConfigCodec.swift` supporting `procs.<name>.{shell, cmd, cwd}` parsing (with relative `cwd` resolution against the YAML directory) and YAML export.
- [x] 2.2 Add unit tests in `Tests/DevBarCoreTests/MprocsConfigCodecTests.swift` covering `shell`, `cmd` arrays, relative/absolute `cwd`, comments, unknown keys, and round-trip import/export, and verify `swift test --filter MprocsConfigCodecTests` passes.

## 3. Docker Classification & Port History Recording

- [x] 3.1 Add `PortClassifier.isDockerPort(_ port: ListeningPort) -> Bool` in `Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift` covering both `.composeService` ports and `containerProxyMarkers` host proxy ports, and verify with unit tests in `Tests/DevBarCoreTests/ProcessTreeAndClassifierTests.swift`.
- [x] 3.2 Implement automatic port history recording, `(workingDirectory, command, port)` deduplication, `isDocker` tagging, `systemNoise` exclusion, and 200-item `lastSeenAt` pruning in `RuntimeStore`, and verify with unit tests in `Tests/DevBarCoreTests/RuntimeStoreHistoryTests.swift`.

## 4. Saved Project Lifecycle & Process Supervision

- [x] 4.1 Add targeted `terminateSupervised(id:)` / supervised-process lookup helpers in `Sources/DevBarCore/Runtime/ProcessSupervisor.swift` and unit tests in `Tests/DevBarCoreTests/ProcessSupervisorTests.swift` verifying single-process stop and project batch stop.
- [x] 4.2 Add Saved Project CRUD, "Save as Project" / "Add to Project", `mprocs.yaml` import/export, `startProject` (`Start All`), `stopProject` (`Stop All`), per-process `start`/`stop`/`restart`, and live-process matching in `RuntimeStore`, and verify with unit tests in `Tests/DevBarCoreTests/RuntimeStoreSavedProjectsTests.swift`.

## 5. Popover Filtering & Unified Display Projections

- [x] 5.1 Implement `RuntimeStore` popover projections that order Saved Projects first, merge live + stopped History items below (omitting items owned by Saved Projects, sorting live before stopped then `lastSeenAt` descending), and enforce `showDockerItems` (default `false`), `showRunningOnly` (default `false`), and `searchQuery` conjunctively.
- [x] 5.2 Add unit tests in `Tests/DevBarCoreTests/RuntimeStoreFilterProjectionTests.swift` verifying default Docker hiding, `Show Docker` toggle, `Running only` toggle, search combination, Saved Projects first ordering, and History deduplication against Saved Projects.

## 6. Menu Bar Popover UI

- [x] 6.1 Update `Sources/DevBarApp/Views/MenuBarPopoverView.swift` to add the filter chips bar (`Docker` off by default, `Running only` off by default) and `+ Project` menu (`New Project...`, `Import mprocs.yaml...`), and verify `swift build` succeeds.
- [x] 6.2 Render Saved Project cards first in `MenuBarPopoverView` (collapsible, `Start All` / `Stop All`, `Edit` / `Export mprocs.yaml...` / `Delete` menu, per-process `Start` / `Stop` / `Restart` / `Logs` controls) plus a project editor sheet/form supporting multi-folder processes.
- [x] 6.3 Render the unified History section below Saved Projects in `MenuBarPopoverView` (live + stopped rows, `Run` for stopped items, `Logs` / `Restart` / `Stop` for running items, `Add to Project` menu, remove item, and `Clear Stopped History`) and verify `swift build` succeeds.

## 7. Full Verification

- [x] 7.1 Run the full test suite (`swift test` / `./scripts/run-tests.sh`) and confirm all existing and new tests pass without regressions.
