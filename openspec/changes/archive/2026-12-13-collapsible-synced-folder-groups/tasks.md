# Tasks

## 1. Persisted expansion preferences

- [x] 1.1 Add `groupExpansionOverrides: [String: Bool]` (default `[:]`) to `AppPreferences`, with a custom `init(from:)` that uses `decodeIfPresent` for every key. Verify with a new `RuntimeStorePreferencesTests` case: decoding a JSON fixture without the key loads all existing fields unchanged and an empty map.
- [x] 1.2 Add a round-trip test: saving preferences with overrides through `PreferencesStore(jsonFileURL:)` and reloading returns identical overrides. Verify that `scripts/run-tests.sh` passes.

## 2. Group identity and app resolution (DevBarCore)

- [x] 2.1 Add the `RuntimeGroupID` (`project:` / `app:` / `app:name:` / `compose:` prefixes) and `RuntimeGroup` value types, with `kind`, `title`, `subtitle`, `folder`, `ports`, `composeStacks`, `processes`, `containers`. Verify that the package builds with `swift build`.
- [x] 2.2 Implement `AppIdentity.resolve(executablePath:processName:)`: use the outermost `.app` component, falling back to the process name. Verify with new `RuntimeGroupLayoutTests` cases:
  - Chrome main and nested Helper paths resolve to `Google Chrome`
  - `/opt/homebrew/bin/redis-server` resolves to `redis-server`
  - a nil path falls back to the process name

## 3. Unified runtime layout projection (DevBarCore)

- [x] 3.1 Implement `RuntimeStore.runtimeLayout`:
  - Start project groups from `buildFolderGrouping().groups`.
  - Attribute `allProcesses` and console containers to project groups by longest canonical-prefix match.
  - Route background ports, system-noise ports, and unattributed processes into `app` groups.
  - Route unattributed containers into `compose` groups.
  - Sort projects as today and Other groups by title.

  Verify with `RuntimeGroupLayoutTests` scenarios:
  - dev server and Compose container land in the same project
  - a port-less `vitest` lands in its project
  - Chrome processes merge into one Other group
  - `redis-server` on `/` lands under Other
- [x] 3.2 Update `FolderRuntimeGroupingTests` and console tests that assert on `backgroundServicePorts` or the flat console lists, so they cover the new projection, keeping the existing properties where views still use them. Verify that `scripts/run-tests.sh` passes.

## 4. Shared expansion state and search behaviour (DevBarCore)

- [x] 4.1 Add `isGroupExpanded(_:kind:)`, `setGroupExpanded(_:_:)` and `toggleGroup(_:kind:)` to `RuntimeStore`. Defaults: project expanded, app/compose collapsed. Overrides equal to the default are removed. Writes go through `updatePreferences`. Verify with tests for defaults, toggle persistence via an injected `PreferencesStore`, and override removal.
- [x] 4.2 Add `effectiveExpansion(for:kind:hasMatches:queryActive:)`: forced expanded while a query is active and the group has matches, stored state otherwise, and the stored state never changes. Verify with a test: a collapsed group with a matching query reports expanded, and clearing the query reports collapsed while the stored override is unchanged.
- [x] 4.3 Make `openConsole(for:)` / `selectConsoleTarget(_:)` expand the group containing the target before selecting it. Verify with a `RuntimeStoreConsoleTests` case: deep-linking to a PID inside a collapsed project sets that project expanded and selects the PID.

## 5. Menu bar popover UI

- [x] 5.1 In `MenuBarPopoverView`, add a leading chevron toggle and an item-count badge to the `folderCard` header, and render port/stack rows only when the card is effectively expanded (using `searchQuery`). Verify by running the app via `scripts/bundle-app.sh` and checking that collapsing a card hides its rows and the state survives closing and reopening the popover.
- [x] 5.2 Replace the "Background Services" block and `systemNoiseSection` with an **Other** caption and collapsible app-group cards built from `runtimeLayout.other` (ports only; empty groups hidden). Verify manually that a Homebrew daemon appears under a collapsed `redis-server` (or similar) group, and that a search for its port auto-expands it.

## 6. Desktop console sidebar UI

- [x] 6.1 Rebuild `ProcessConsoleWindowView.sidebarView`:
  - one `Section` per project group with a chevron header, then an "Other" header and one `Section` per app/compose group;
  - rows keep their existing tags and selection binding;
  - scope is applied before grouping and sort order within each group;
  - empty groups are hidden.

  Verify manually that selecting rows still streams logs, and that changing the sort order reorders rows within groups only.
- [x] 6.2 Wire chevrons to the shared `toggleGroup`, and apply `effectiveExpansion` using `consoleSearchQuery`. Verify manually that collapsing `my-saas` in the desktop window shows it collapsed in the menu bar popover, and that expanding an Other group in the popover updates the open desktop sidebar live.

## 7. Integration check

- [x] 7.1 Run `scripts/run-tests.sh` (all green). Then do an end-to-end pass with the bundled app, covering:
  - the default states (projects expanded, Other collapsed)
  - sync between the two surfaces
  - collapse state after a relaunch
  - search auto-expand and restore
  - Logs deep-link into a collapsed project
