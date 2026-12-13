# Design

## Context

See `proposal.md` for motivation and `specs/runtime-group-layout/spec.md` for the required behaviour.

Current state relevant to the approach:

- `RuntimeStore.buildFolderGrouping()` builds `FolderRuntimeGroup`s, keyed by the canonical `folderPath`, from dev-tier ports and merged Compose stacks. Ports that are not in a project folder go to `backgroundPorts`. `systemNoisePorts` are a separate list, shown in the menu bar behind `AppPreferences.showSystemNoisePorts`.
- The desktop sidebar (`ProcessConsoleWindowView.sidebarView`) renders `filteredConsoleContainers` and `filteredConsoleProcesses` (scope → search → sort) as two flat `List` sections with `selection: $store.selectedConsoleTarget`.
- `SystemProcess` exposes `workingDirectory` and `executablePath`. `ListeningPort` exposes `pid`, `processName`, `executablePath`, `workingDirectory` and `rootWorkingDirectory`. `ConsoleSidebarContainerItem` exposes `workingDirectory` and `projectName`.
- `AppPreferences` uses *synthesized* `Codable`. Adding a non-optional stored property without custom decoding would break loading of existing saved preferences.
- Both surfaces observe the same `@Observable @MainActor RuntimeStore` instance. Shared in-memory state therefore syncs live with no extra plumbing.

## Goals / Non-Goals

**Goals:**
- One group-identity and expansion model in `DevBarCore`, consumed by both views and unit-testable without SwiftUI.
- Keep `buildFolderGrouping()` as the single source of project-folder resolution. Extend it rather than duplicate its logic.
- Backward-compatible preference decoding.

**Non-Goals:**
- Nested sub-groups (e.g. monorepo `apps/web` vs `apps/api`) or grouping by process tree.
- Persisting per-surface state, scroll position, or the desktop selection.
- Changing polling cadence, `PortProbe`, `ProcessSupervisor`, or Docker integration.
- Showing the full non-port process inventory in the menu bar. The menu bar still lists only ports and Compose stacks.

## Decisions

### 1. Stable group identity: `RuntimeGroupID`
- **Choice**: A `String`-backed identity with namespaced prefixes:
  - `project:<canonical folderPath>`
  - `app:<outermost .app bundle path>`, or `app:name:<processName>` when there is no bundle
  - `compose:<projectName>` for containers outside project folders
- **Rationale**: These keys are human-debuggable in the persisted JSON, survive relaunches (paths and bundle paths are stable, PIDs are not), and are identical on both surfaces because both are derived in `DevBarCore`.
- **Alternatives**: hashing (opaque, no benefit); PID-based keys (not stable).

### 2. App identity resolution
- **Choice**: A pure helper `AppIdentity.resolve(executablePath:processName:)`. It scans the path components and picks the **outermost** component ending in `.app`. The display name is that component without `.app`. If no component ends in `.app`, it falls back to `processName`.
- **Rationale**: Helper apps are nested inside the parent bundle (`Google Chrome.app/.../Google Chrome Helper.app`), so taking the outermost bundle merges them under the parent app. `NSRunningApplication` / LaunchServices were not chosen because they only cover GUI apps, cost more per poll, and can't be unit-tested.

### 3. Unified projection in `RuntimeStore`
- **Choice**: Add value types:
  - `RuntimeGroup { id: RuntimeGroupID, kind: .project | .app | .compose, title, subtitle, folder: FolderRuntimeGroup?, ports, composeStacks, processes: [SystemProcess], containers: [ConsoleSidebarContainerItem] }`
  - a projection `runtimeLayout: (projects: [RuntimeGroup], other: [RuntimeGroup])`
- **How the projection is built**:
  1. Project groups start from `buildFolderGrouping().groups`. The order is unchanged: by name, then by path.
  2. Host processes and containers are attributed to the project group whose `folderPath` is equal to, or the longest prefix of, their canonical working directory.
  3. Everything else goes to app or compose groups:
     - background ports and system-noise ports, resolved through the process (looked up by `pid` in `allProcesses`) or through the port's own `executablePath` / `processName`;
     - unattributed processes;
     - unattributed containers, grouped by Compose project.
  4. Other groups are sorted by title, case-insensitively.
- **Surface filtering**: the menu bar uses only `ports` and `composeStacks`, and hides groups left empty after that filter. The desktop sidebar uses `processes` and `containers`, after scope and search filtering.
- **Rationale**: One function decides membership, so the two surfaces can't drift. Reusing `buildFolderGrouping()` keeps the worktree, system-prefix, and temp-directory rules from `group-items-by-folder`.
- **Alternative**: separate grouping logic in each view. Rejected: it duplicates path rules and breaks the sync guarantee.

### 4. Expansion state: overrides only, stored in `AppPreferences`
- **Choice**:
  - Add `groupExpansionOverrides: [String: Bool]` to `AppPreferences`. Add a custom `init(from:)` that uses `decodeIfPresent` for this key and keeps every existing key working.
  - `RuntimeStore` exposes:
    - `isGroupExpanded(_ id: RuntimeGroupID, kind:) -> Bool`, returning the override, or else the default (`project` → true, `app`/`compose` → false);
    - `setGroupExpanded(_:_:)`, which writes through `updatePreferences`;
    - `toggleGroup(_:)`.
  - An override that matches the default is removed, so the map stays small.
- **Rationale**: Storing only deviations keeps new groups at the agreed defaults. Writing through `updatePreferences` reuses the existing persistence path, so persistence and live cross-surface sync come together.
- **Alternatives**: a separate `UserDefaults` key (a second persistence path with no benefit); storing a full expanded set (new project groups would wrongly default to collapsed).
- **Growth**: The map can grow with stale keys for folders or apps that are no longer seen. That is acceptable at this scale. Pruning is a deferred question below.

### 5. Search auto-expansion
- **Choice**: A view-facing helper `effectiveExpansion(for:kind:queryActive:) -> Bool` returns `true` when the surface's query (`searchQuery` for the menu bar, `consoleSearchQuery` for the desktop) is non-empty and the group has matches after filtering. Otherwise it returns `isGroupExpanded`. Toggling while a search is active writes the stored override as usual.
- **Rationale**: The search state is per surface, but the stored state is shared, which matches spec decision 4.

### 6. Menu bar rendering
- **Choice**:
  - The `folderCard` header gets a leading chevron button and an item-count badge. Rows render only when expanded.
  - The "Background Services" block and `systemNoiseSection` are replaced by an **Other** caption followed by compact app-group cards: chevron, title, count, then `portRow`s when expanded.
  - `showSystemNoisePorts` stays in `AppPreferences` for decode compatibility but is no longer read.
- **Rationale**: App groups are collapsed by default, so system noise stays hidden without a separate toggle, and the layout matches the desktop.

### 7. Desktop sidebar rendering
- **Choice**: Keep `List(selection:)`, with a `Section` per project group and a "Other" header followed by a `Section` per app group.
  - Each section header carries a chevron, which toggles the shared state.
  - Rows (`processSidebarRow` / `containerSidebarRow`, with the same tags) render only when the group is effectively expanded.
  - Within each group, `consoleSortOrder` is applied to the processes.
  - The `consoleScope` filter runs before grouping. Empty groups are hidden.
- **Deep link**: `openConsole(for:)` and `selectConsoleTarget` look up the group that contains the target and call `setGroupExpanded(id, true)` before selecting it.
- **Rationale**: Conditional rows inside a `Section` with a custom header give exact control over the bound state and keep `List` selection and tags intact. `DisclosureGroup(isExpanded:)` inside `List` is a fallback if the custom header looks wrong in the `.sidebar` style.
- **Alternative**: `OutlineGroup`. Rejected because it owns its expansion state internally, which can't be shared or persisted.

## Risks / Trade-offs

- [Projection cost on every poll, with hundreds of processes and longest-prefix matching] → Precompute a sorted array of project paths once per projection. Matching is O(P·G) with a small G. Compute `runtimeLayout` once per view body and pass it down.
- [Removing the "Background Services" heading may surprise existing users] → The Other groups show the same ports. Called out as a UI change in the proposal.
- [Stale override keys accumulate] → Negligible size. Deferred pruning (see Open Questions).
- [`List` `.sidebar` style may render custom section headers inconsistently on older macOS] → Fall back to `DisclosureGroup(isExpanded:)` bound to the same store accessors. The behaviour is identical.
- [Changing `AppPreferences` decoding could lose settings] → Unit test that decodes a JSON fixture missing the new key and asserts all old fields round-trip.

## Migration Plan

- No data migration. On first launch, the new key is absent and decodes to `[:]`.
- Rollback: older builds ignore the unknown `groupExpansionOverrides` key, because synthesized `Decodable` skips unknown keys.

## Open Questions

- Should overrides for groups unseen for N days be pruned? This can be decided later without changing the specs or the approach.
