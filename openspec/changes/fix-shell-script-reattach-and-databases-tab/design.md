# Design

## Context

See `proposal.md` for motivation and `specs/` for behavioral requirements. Across `DevBarCore` and `DevBarApp`, two constraints shape the design:

1. **Process tree & relaunch boundaries**: `ProcessTreeResolver.resolveRoot` (`Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift`) walks `ppid` links up to 16 hops, stopping at hard boundaries (`launchd`, terminals, IDEs, `DevBarApp`, `mprocs`, `.app` bundles) and at shell processes (`sh`, `bash`, `zsh`, etc.) unless `isWalkableIntermediateSubshell` sees an inline `-c` flag with a non-boundary parent. Script-file shells (e.g., `/bin/bash ./run-local.sh rest-api`) have no `-c` flag before the script path, so traversal stops below the shell at the child binary. On relaunch, `ProcessSupervisor` starts with empty in-memory state and `RuntimeStore` clears `allProcesses` whenever the Process Console Window is closed (`isConsoleWindowOpen == false`), while `SavedProjectProcess` matching requires exact working directory equality (`procDir == portDir`) and direct `commandsAreEquivalent` equality.
2. **Category tab & container metadata**: `RuntimeTab` (`Sources/DevBarCore/Models/DomainModels.swift`) currently defines `.dev`, `.docker`, and `.other`. `DockerComposeParser.parseDockerPSJSONLines` (`Sources/DevBarCore/Docker/DockerComposeParser.swift`) decodes `Image` from `docker ps -a --format '{{json .}}'` but discards it on Compose services, and standalone non-Compose containers are omitted from `RuntimeStore.allConsoleContainers`. `RuntimeStore.consoleRuntimeLayout` only loads containers when `consoleTab == .docker`.

## Goals / Non-Goals

**Goals:**
- Preserve script-file shell invocations (`sh`/`bash`/`zsh` executing `.sh` files) in `ProcessTreeResolver` and normalize them cleanly for display and Saved Project command equivalence.
- Re-attach running Saved Project processes (including `./*.sh` scripts launched by DevBar before quit or launched externally) across DevBar restarts using ancestor matching, subdirectory-safe path resolution, and PID-reuse-validated persisted hints—working in both Popover-only mode and Console Window mode.
- Classify Saved Project and workspace `.sh` processes under `Dev` rather than `Other`, while routing unowned host database servers and Docker database containers (Compose and standalone) into the new `DB` (`Databases`) tab.
- Keep `PortTier`, `folderGroups`, `backgroundServicePorts`, and `PortHistoryItem` tracking compatible with existing grouping and history features.

**Non-Goals:**
- Re-attaching live stdout/stderr `Pipe` streams from a terminated DevBar process instance (POSIX pipes cannot survive parent exit; re-attached processes stream via open log files / unified log, or re-establish pipes on Restart).
- Replacing `ComposeStack` stack-level lifecycle rows in the `Docker` tab (stack-level `Up`/`Restart`/`Stop` remains in `Docker`, while database container ports and Console container rows route to `DB`).

## Decisions

### 1. Script-file shell walking and command equivalence (`ProcessTreeResolver`)
- **Choice**: Distinguish **inline-script subshells** (`hasInlineScriptFlag`: `-c` appears before any positional argument) from **script-file shells** (`isScriptFileShell`: `sh`/`bash`/`zsh`/`dash`/`ksh` where the first non-option positional argument before any `--` or `-c` ends with `.sh`, `.bash`, or `.zsh`, skipping option-argument pairs such as `-o pipefail`).
  - In `resolveRoot`, when `parent` is a script-file shell, always step into `parent`, then let the following iteration stop at any hard boundary, interactive shell (`-zsh`), or boundary-launched inline shell (`/bin/zsh -lic "..."`).
  - In `isWalkableIntermediateSubshell`, allow an inline subshell (e.g., `sh -c "..."`) to walk up into a script-file shell parent rather than stopping at the leaf.
  - Keep `resolved.command` as the full script-shell command (e.g., `/bin/bash ./run-local.sh rest-api`) so restarts preserve the interpreter, while updating `displayName(forCommand:)` / `resolveDisplayName` to extract the script basename plus concise positional subcommand (e.g., `start-minio.sh`, `run-local.sh rest-api`).
  - Extend `commandsAreEquivalent` (plus a working-directory-aware helper for `RuntimeStore`) to canonicalize optional leading `KEY=VALUE` assignments, optional shell interpreter + flags (`sh`/`bash`/`zsh`), normalized script paths (resolving relative `./...` paths against working directory when available), and trailing arguments.
- **Alternatives considered**: Stripping the shell interpreter inside `normalizeRunnerCommand`. Rejected because `.sh` files without executable permissions or shebangs require the explicit interpreter on relaunch.

### 2. Relaunch re-attachment with ancestor matching + persisted PID/PGID hints (`CProcSupport`, `PortProbe`, `AppPreferences`, `RuntimeStore`)
- **Choice**: Combine deterministic live matching with an optional lightweight `SavedProcessAttachmentHint` persisted in `AppPreferences` (`savedProcessAttachmentHints: [String: SavedProcessAttachmentHint]`, decoded via `decodeIfPresent ?? [:]`):
  - **Hint schema**: Stores `pid`, `rootPID`, `pgid`, optional `processStartTimeMicros` (exposed via `uint64_t start_time_usec` from `proc_bsdinfo.pbi_start_tvsec/tvusec` in `devbar_pid_snapshot` and optional `RawProcessInfo.startTimeMicros = nil`), canonical `workingDirectory`, normalized `command`, and `updatedAt`.
  - **Lifecycle**: Hints are written/updated only when a saved process is launched or newly matched to a different PID/PGID, and removed when explicitly stopped, edited, deleted, or confirmed dead—avoiding extra disk writes during idle polling.
  - **Validation against PID reuse**: A persisted hint matches a candidate live process only if `uid` matches (or root), `hint.workingDirectory`/`hint.command` still match the saved definition, `startTimeMicros` matches within tolerance whenever both timestamps exist, and either `pgid == hint.pgid` (`> 1`) or workspace/ancestor/port validation holds.
  - **Ancestor & subdirectory matching**: When matching `SavedProjectProcess` to `ListeningPort` or `SystemProcess`, check `rootCommand` plus live `ppid` ancestors (unwrapping boundary `-lic` wrappers like `/bin/zsh -lic "exec 1>&3 3>&-; ./run-local.sh rest-api"` if a script ran without spawning a separate shebang shell), and allow `portDir` inside `procDir` (`hasPrefix(procDir + "/")`) when script path resolution, expected port, or a validated hint confirms identity.
  - **Popover-only visibility**: When `isConsoleWindowOpen == false`, `performRefresh()` inspects active hinted PIDs directly via `portProbe.inspectProcess(pid:)` so non-listening saved processes with hints still re-attach without triggering `scanAllProcesses()`.
- **Alternatives considered**: Always calling `scanAllProcesses()` during background/popover polling. Rejected for battery/CPU cost when a targeted `inspectProcess(pid:)` check on active hints suffices.

### 3. `Dev` classification for Saved Projects and workspace `.sh` scripts
- **Choice**:
  - In `PortClassifier.buildListeningPort` and `PortClassifier.tab(for process: SystemProcess, ...)`: detect workspace `.sh` script invocations (`isScriptFileShell` or leading `./*.sh` command whose working directory passes `RuntimeStore.isProjectFolderPath` or matches a workspace) and promote non-database, non-explicit-system-noise entries from `.systemNoise` to `.unattachedDev` -> `.dev`.
  - In `RuntimeStore`: `savedProjectOwnedPIDs()` expands to include hint-matched and ancestor-matched PIDs plus all descendants; `inferredConsoleTab(for:)` and `consoleTab(for:hostPortsByPID:)` force `.dev` for processes/ports owned by a `SavedProject` so Saved Project processes never appear in `Other` or duplicate into `DB`.
- **Alternatives considered**: Removing `WorkspaceRepoIndex` Git-only check globally. Rejected because non-Git folders with arbitrary macOS GUI apps should still respect `.systemNoise`, whereas explicit `.sh` project scripts and Saved Projects clearly indicate developer workloads.

### 4. Four-tab `RuntimeTab` (`Dev`, `DB`, `Docker`, `Other`) and Database detection
- **Choice**:
  - Update `RuntimeTab` to `case dev`, `case databases`, `case docker`, `case other` with `displayName` `"Dev"`, `"DB"`, `"Docker"`, `"Other"` and `systemImage` `"cylinder.split.1x2"` for `.databases`. Short label `"DB"` ensures all four segments fit cleanly within the Console sidebar's `240pt` minimum width and Popover's `448pt` width.
  - Preserve `imageName: String? = nil` on `ComposeServiceInstance`, `ListeningPort` (`containerImageName`), and `ConsoleSidebarContainerItem`, populated from `RawDockerPSRow.Image` in `DockerComposeParser`. Extend `ParsedComposeSnapshot` / `ComposeRuntimeUpdate` / `applyComposeSnapshot` (default `standaloneContainers: []`) to surface standalone `docker ps` containers into `allConsoleContainers`, and update `RuntimeStore.resolveContainerTarget(for:)` to handle 3-part standalone IDs (`compose:<port>:<containerID>`).
  - Centralize database classification in `PortClassifier`:
    - **Host databases**: match leaf `executablePath` basename, `processName`, and normalized command against known datastore binaries/prefixes (`postgres`, `postmaster`, `pg_ctl`, `pgbouncer`, `mysqld`, `mariadbd`, `redis-server`, `redis-sentinel`, `valkey-server`, `keydb-server`, `dragonfly`, `memcached`, `mongod`, `mongos`, `clickhouse`, `clickhouse-server`, `minio`, `cockroach`, `influxd`, `qdrant`, `meilisearch`, `typesense-server`, `surreal`, `etcd`, `duckdb`, etc.) and JVM DB markers (`org.neo4j`, `elasticsearch`, `opensearch`). Keep host DB `PortTier` as `.workspaceOwned` / `.unattachedDev` so `folderGroups`, `backgroundServicePorts`, `unattachedDevPorts`, and `PortHistoryItem` remain backward-compatible.
    - **Docker databases**: match Compose and standalone containers via tokenized `serviceName` (`db`, `database`, `postgres`, `postgresql`, `pg`, `pgvector`, `timescaledb`, `postgis`, `mysql`, `mariadb`, `redis`, `valkey`, `dragonfly`, `memcached`, `mongo`, `mongodb`, `clickhouse`, `minio`, `cockroach`, `cockroachdb`, `qdrant`, `meilisearch`, `typesense`, `influxdb`, `neo4j`, `cassandra`, `etcd`, `surrealdb`, `elasticsearch`, `opensearch`), stripped/tokenized `imageName`, and unambiguous DB ports (`5432`, `3306`, `33060`, `6379`, `6380`, `27017`, `27018`, `27019`, `1433`, `1521`, `9042`, `8123`, `26257`, `7687`, `11211`, `9200`, `6333`, `6334`, `7700`, `8086`, `2379`).
  - Route `ConsoleSidebarContainerItem`s in `RuntimeStore.consoleRuntimeLayout` and `filteredConsoleContainers` for both `.databases` and `.docker`, and route `PortHistoryItem`s for `.databases` vs `.docker` vs `.dev` when history mode is enabled.
- **Alternatives considered**: Classifying host ports as databases by well-known port number alone (`9000`, `5432`, etc.). Rejected because host processes like `OrbStack Helper` or web dev servers can bind `:9000` (already covered in existing tests); host classification relies on executable/command identity, while Docker containers use service name, image name, and unambiguous DB ports.

## Risks / Trade-offs

- [PID reuse across reboots or long uptime causes false re-attachment] → Validate persisted hints using kernel `pbi_start_tvsec`/`pbi_start_tvusec` when available plus UID, PGID, and workspace/command checks; drop invalid hints automatically.
- [Scripts using `exec` or detaching into a new session without a listening port or active Console scan] → Validated `PID`/`PGID` hints re-attach `exec`-ed processes via `inspectProcess(pid:)` even in Popover-only mode; externally started portless scripts require Console scan (`allProcesses`) to appear.
- [Generic Docker container names (e.g., `app` on non-standard port `15432`) without `imageName` in synthetic tests] → Capture `RawDockerPSRow.Image` for all real `docker ps` snapshots and preserve service-name + port matching for synthetic fixtures without `imageName`.
- [Existing tests assert `.docker` for `postgres`/`redis`/`db` container fixtures] → Update those test expectations (`RuntimeStoreConsoleTests`, `RuntimeStoreFilterProjectionTests`) to assert `.databases` (`DB`) and keep non-DB container tests asserting `.docker`.
