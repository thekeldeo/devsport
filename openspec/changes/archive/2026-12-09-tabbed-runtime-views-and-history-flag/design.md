# Design

## Context

See `proposal.md` for motivation and scope. Currently:
- `MenuBarPopoverView` uses two filter chips (`Docker` and `Running only`) and renders a single flat `History` section mixing live dev ports, stopped `PortHistoryItem` entries, and Docker ports, while hiding `PortTier.systemNoise` ports altogether.
- `ProcessConsoleWindowView` uses `ConsoleProcessScope` (`All | User | Ports & Docker`), where `All` and `User` show hundreds of non-listening macOS processes, and `Ports & Docker` mixes dev ports, Docker containers, and macOS app ports in `Other`.
- `PortClassifier` already classifies ports into `.workspaceOwned`, `.unattachedDev`, and `.systemNoise`, and exposes `PortClassifier.isDockerPort(_:)`.
- `RuntimeStore.recordPortHistory(for:at:)` records `PortHistoryItem` entries on every refresh and `popoverProjection` merges `preferences.portHistory` into the popover list.

## Goals / Non-Goals

**Goals:**
- Unify both the Menu Bar Popover and the Process Console Window sidebar around a shared `RuntimeTab` (`dev`, `docker`, `other`) defaulting to `.dev`.
- Route listening ports, supervised processes, and Docker containers cleanly using `PortClassifier` so `Dev` is focused on user developer runtimes/workspaces, `Docker` on Compose stacks/containers/proxies, and `Other` on non-dev macOS app ports.
- Gate all process history recording and stopped-history UI behind `DevBarFeatureFlags.isProcessHistoryEnabled` (default `false`) without deleting history persistence or existing `AppPreferences` fields.

**Non-Goals:**
- Adding a user-facing Settings toggle for `isProcessHistoryEnabled` (this will be enabled in code when ready).
- Deleting `PortHistoryItem` or `AppPreferences.portHistory` decoding/encoding (existing persisted preferences must remain backward-compatible).
- Introducing a separate tab for non-listening macOS background processes in the Console sidebar.

## Decisions

### 1. Shared `RuntimeTab` enum (`Dev | Docker | Other`)
- **Decision:** Define `public enum RuntimeTab: String, CaseIterable, Equatable, Hashable, Sendable` in `DevBarCore/Models/DomainModels.swift` with cases `.dev`, `.docker`, `.other`, `displayName` (`"Dev"`, `"Docker"`, `"Other"`), and `systemImage`.
- **Rationale:** Using a single type for both `RuntimeStore.selectedPopoverTab` and `RuntimeStore.consoleTab` guarantees identical tab ordering, labels, and classification rules across both UIs.
- **Alternative considered:** Keeping `ConsoleProcessScope` separate from a new popover tab enum. Rejected because it duplicates tab mapping logic and risks divergence between the Popover and Console.

### 2. Feature Flag via `DevBarFeatureFlags` injected into `RuntimeStore`
- **Decision:** Add `public struct DevBarFeatureFlags: Equatable, Sendable` with `public var isProcessHistoryEnabled: Bool` (default `false`) and `public static let default = DevBarFeatureFlags()`, injected into `RuntimeStore.init(featureFlags: DevBarFeatureFlags = .default, ...)`.
- **Rationale:** Dependency injection via `RuntimeStore` makes it trivial to keep history disabled in production (`isProcessHistoryEnabled = false`) while still allowing unit tests to exercise both disabled and enabled paths deterministically without global mutable state.
- **Alternative considered:** Compile-time `#if` flag. Rejected because unit tests could not test both states in a single test run.

### 3. Category Classification in `PortClassifier`
- **Decision:** Add two pure helpers on `PortClassifier`:
  - `tab(for port: ListeningPort) -> RuntimeTab`: returns `.docker` if `isDockerPort(port)` is true; `.other` if `port.tier == .systemNoise`; otherwise `.dev` (`.workspaceOwned` and `.unattachedDev`).
  - `tab(for process: SystemProcess, hostPortsByPID: [Int32: [ListeningPort]], workspaceMatch: WorkspaceMatch?) -> RuntimeTab`: if any listening port on the PID classifies as `.docker`, return `.docker`; if `process.isSupervised`, return `.dev`; otherwise use `classify(process:workspaceMatch:)` (`.systemNoise` -> `.other`, else `.dev`).
- **Rationale:** Reuses existing `PortClassifier` heuristics (`devRuntimePrefixesAndNames`, `containerProxyMarkers`, `explicitSystemNoiseNames`, workspace matching) with zero duplicate logic.

### 4. `RuntimeStore` Projections, Scoping, and Auto-Tab Switching
- **Decision:**
  - Replace `consoleScope: ConsoleProcessScope` with `consoleTab: RuntimeTab = .dev` and add `selectedPopoverTab: RuntimeTab = .dev`.
  - `popoverProjection`:
    - `savedProjects`: populated only when `selectedPopoverTab == .dev`.
    - `composeStacks`: populated only when `selectedPopoverTab == .docker`.
    - `historyItems` (live ports + optional stopped history): includes live ports from `allCombinedPorts` whose `PortClassifier.tab(for: port) == selectedPopoverTab` (omitting Saved Project-owned ports in `.dev`). Stopped `preferences.portHistory` rows are included only when `featureFlags.isProcessHistoryEnabled` is `true` (and filtered by `selectedPopoverTab`).
  - `consoleSavedProjects`: returns `[]` when `consoleTab != .dev`.
  - `consoleRuntimeLayout`: restricts host processes to listening or supervised processes (`!$0.listeningPorts.isEmpty || $0.isSupervised`), excluding Saved Project-owned PIDs; filters host processes by `PortClassifier.tab(for: ...)` matching `consoleTab`; includes `allConsoleContainers` only when `consoleTab == .docker`.
  - `openConsole(...)` methods set `consoleTab` to match the opened target (`.dev` for saved processes and dev ports, `.docker` for containers and docker ports, `.other` for other app ports) before calling `openConsoleWindow()`.
  - `recordPortHistory(for:at:)` returns immediately at the top when `!featureFlags.isProcessHistoryEnabled`.

### 5. UI Updates in Popover and Console Window
- **Decision:**
  - `MenuBarPopoverView`: replace `filterBar`'s `Docker` chip with `M3SegmentedControl(options: RuntimeTab.allCases, selection: $store.selectedPopoverTab, title: \.displayName)`. Show the `Running only` chip and `Clear Stopped` button only when `store.featureFlags.isProcessHistoryEnabled` is `true`. Use tab-aware section headers (`Active Ports`, `Docker Ports`, `Other App Ports`) when history is disabled, and tab-aware empty states.
  - `ProcessConsoleWindowView`: bind `M3SegmentedControl` to `$store.consoleTab` with `RuntimeTab.allCases` and update the empty-state message to reference `store.consoleTab.displayName`.

## Risks / Trade-offs

- **Existing tests expecting `ConsoleProcessScope` or enabled history** → Update `RuntimeStoreHistoryTests` to pass `featureFlags: DevBarFeatureFlags(isProcessHistoryEnabled: true)` for enabled-history tests and add dedicated tests for default-disabled history. Update `RuntimeStoreFilterProjectionTests` and `RuntimeStoreConsoleTests` to assert the new 3-tab behavior.
- **Unused preference flags (`showDockerItems`, `showRunningOnly`) in `AppPreferences`** → Keep them in `AppPreferences` `Codable` schema with defaults so existing user preference JSON/UserDefaults decode cleanly without migration errors.

## Migration Plan

1. Add `RuntimeTab` and `DevBarFeatureFlags` to `DevBarCore`.
2. Add `PortClassifier.tab(for:)` helpers and update `RuntimeStore` state, projections, and history gating.
3. Update `MenuBarPopoverView` and `ProcessConsoleWindowView` to render the 3-tab controls and hide disabled history UI.
4. Update and run `swift test` to verify all unit and integration tests pass.
