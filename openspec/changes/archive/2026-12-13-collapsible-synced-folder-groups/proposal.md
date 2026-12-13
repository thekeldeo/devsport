# Proposal

## Why

The menu bar shows always-expanded project folder cards. The desktop Process Log Console sidebar shows a flat Containers/Processes list with no project concept. With several active projects the popover becomes long, and the two surfaces present the same runtime in two unrelated shapes. Users want to collapse projects they are not working on and see the same project-first layout in both places.

## What Changes

- Each project folder group (Git worktree or plain project folder) gets an expand/collapse chevron in both the menu bar popover and the desktop console sidebar.
- Everything that does not belong to a project goes under a single **Other** section, grouped by owning application: the outermost `.app` bundle, falling back to the process name. Containers outside a project folder are grouped by Compose project.
- Expand/collapse state is shared between the menu bar and the desktop app (one source of truth in `RuntimeStore`) and persisted across relaunches in `AppPreferences`.
- Defaults: project groups start expanded. "Other" app groups start collapsed. Only explicit user overrides are stored.
- While a search query is active, every group with a matching item is shown expanded. The stored state is untouched and comes back when the query is cleared.
- The desktop sidebar is restructured from `Containers (n)` / `Processes (m)` sections into project groups (processes + containers) followed by **Other** app groups. Scope filtering, search, sort order (applied within each group), and row selection/deep-linking keep working.
- **BREAKING (UI)**: the menu bar "Background Services" section and the "Hidden: N system/app ports" disclosure are replaced by **Other** app groups, which are collapsed by default. The `showSystemNoisePorts` preference stays decodable but no longer drives the UI.

## Capabilities

### New Capabilities
- `runtime-group-layout`: Covers the shared project-first group layout used by the menu bar popover and the desktop console sidebar:
  - assigning items to project groups vs. "Other" app groups
  - expand/collapse behaviour and defaults
  - persistence of collapse state, shared across both surfaces
  - auto-expansion while searching

### Modified Capabilities
<!-- None: `openspec/specs/` holds no archived capabilities yet. The related `folder-runtime-grouping` (change `group-items-by-folder`) and `macos-log-console-window` (change `macos-process-log-console`) specs are still unarchived. This change builds on them and adds its behaviour as a new capability rather than editing their deltas. -->

## Impact

- **DevBarCore**
  - `RuntimeStore`: new unified group projection for host processes, containers and ports; expansion state API; search-aware expansion.
  - `AppPreferences`: new persisted expansion-override map, with backward-compatible decoding.
  - New helper that derives the app identity from `executablePath`.
- **DevBarApp**
  - `MenuBarPopoverView`: collapsible folder cards; Other app groups replace Background Services and the system-noise section.
  - `ProcessConsoleWindowView`: grouped sidebar using disclosure sections.
- **Tests**: new unit tests in `DevBarCoreTests` for group assignment, app identity, default/override expansion, persistence round-trip, and search auto-expansion. Existing folder-grouping and console tests are updated where section structure changed.
- **Unchanged**: polling, probing, process supervision, and Docker integration.
