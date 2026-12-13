# runtime-group-layout Specification

## Purpose

Defines the shared, project-first group layout used by both the menu bar popover and the desktop Process Log Console sidebar. It covers how runtime items are assigned to project groups or to app groups under "Other", how groups expand and collapse, and how that collapse state stays in sync and persists across both surfaces.

## Requirements

### Requirement: Assign runtime items to project groups
The system SHALL place each host process, listening port, and container whose working directory resolves inside a project folder (Git worktree root or non-system project folder) into that folder's project group, and SHALL use the same project groups, identities, and ordering on the menu bar and desktop surfaces.

#### Scenario: Dev server process and its Compose containers grouped under one project
- **WHEN** a `node` process with working directory `~/code/my-saas/apps/web` listens on `:3000` and a Compose stack rooted at `~/code/my-saas` runs a `db` container
- **THEN** both surfaces show a `my-saas` project group containing `:3000`. The desktop sidebar's `my-saas` group also lists the `node` process and the `db` container

#### Scenario: Process without ports inside an active project folder
- **WHEN** a `vitest` process with working directory `~/code/my-saas` is running without listening ports, and `my-saas` is a project group
- **THEN** the desktop sidebar lists `vitest` inside the `my-saas` project group rather than under Other

### Requirement: Group non-project items by owning application under Other
The system SHALL place every runtime item that does not belong to a project group into a single Other section, grouped by owning application. The application is identified by the outermost `.app` bundle in the executable path, or else by the process name. Containers outside project folders SHALL be grouped by Compose project name.

#### Scenario: Browser helper processes grouped under their application
- **WHEN** processes run from `/Applications/Google Chrome.app/Contents/MacOS/Google Chrome` and `/Applications/Google Chrome.app/Contents/Frameworks/.../Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper`
- **THEN** the desktop sidebar shows a single `Google Chrome` group under Other containing all of these processes

#### Scenario: Daemon without an app bundle grouped by process name
- **WHEN** `redis-server` runs from `/opt/homebrew/bin/redis-server` with working directory `/` and listens on `:6379`
- **THEN** both surfaces show `:6379` inside a `redis-server` group under Other

#### Scenario: Other section placed after all project groups
- **WHEN** both project groups and Other groups exist
- **THEN** each surface renders all project groups first, followed by the Other section and its app groups

### Requirement: Expand and collapse each group
The system SHALL show an expand/collapse control on every project group and every Other app group header. Collapsing a group SHALL hide its rows while keeping the header, its name, and an item count visible.

#### Scenario: Collapsing a project group in the menu bar
- **WHEN** the user clicks the chevron on the expanded `my-saas` project group in the menu bar popover
- **THEN** the group's port and Compose rows are hidden, and the header still shows `my-saas`, its branch, its folder actions, and an item count

### Requirement: Default expansion state
The system SHALL show project groups expanded and Other app groups collapsed unless the user has explicitly changed that group's state.

#### Scenario: First appearance of groups
- **WHEN** a project group `api` and an Other app group `Docker Desktop` appear for the first time
- **THEN** `api` is shown expanded and `Docker Desktop` is shown collapsed

### Requirement: Share expansion state between menu bar and desktop app
The system SHALL keep one expansion state per group, shared by the menu bar popover and the desktop console sidebar. A change on one surface SHALL appear on the other without user action.

#### Scenario: Collapsing in the desktop app reflects in the menu bar
- **WHEN** the user collapses the `my-saas` project group in the desktop console sidebar and then opens the menu bar popover
- **THEN** the `my-saas` folder card in the popover is collapsed

#### Scenario: Expanding an Other group in the menu bar reflects in the desktop app
- **WHEN** the user expands the `redis-server` group under Other in the menu bar popover while the desktop console window is open
- **THEN** the `redis-server` group in the desktop sidebar becomes expanded

### Requirement: Persist expansion state across relaunches
The system SHALL persist each group's user-chosen expansion state, keyed by stable group identity (project folder path, app identity, or Compose project), and SHALL restore it after relaunch. Existing preference data without stored state SHALL load without error and use the defaults.

#### Scenario: Collapsed project stays collapsed after relaunch
- **WHEN** the user collapses the `my-saas` project group, quits DevBar, and relaunches it while `my-saas` is still active
- **THEN** `my-saas` is shown collapsed on both surfaces

#### Scenario: Upgrading from preferences saved before this change
- **WHEN** DevBar launches with preferences saved by a version that has no stored expansion state
- **THEN** preferences load successfully, all other settings are kept, and groups use the default expansion state

### Requirement: Auto-expand matching groups while searching
The system SHALL, while a non-empty search query is active on a surface, show every group that has a matching item as expanded, regardless of its stored state. The stored state SHALL NOT change, and SHALL apply again once the query is cleared.

#### Scenario: Search reveals a match inside a collapsed group
- **WHEN** the `Google Chrome` group under Other is collapsed and the user types `9222` into the desktop sidebar search, matching a Chrome process listening on `:9222`
- **THEN** the `Google Chrome` group is shown expanded with the matching process visible

#### Scenario: Clearing the search restores stored state
- **WHEN** the user clears that search query
- **THEN** the `Google Chrome` group returns to collapsed

### Requirement: Preserve selection, sorting, and scope within grouped desktop sidebar
The system SHALL apply the desktop sidebar's scope filter before grouping and its sort order within each group. Selecting a row or deep-linking from the menu bar SHALL select the target and expand the group containing it.

#### Scenario: Deep-linking into a process inside a collapsed group
- **WHEN** the `my-saas` project group is collapsed and the user clicks Logs on `:3000` in the menu bar popover
- **THEN** the desktop console window opens, the `my-saas` group is expanded, and the `node` process for `:3000` is selected

#### Scenario: Sort order applied inside groups
- **WHEN** the sidebar sort order is CPU and the `Google Chrome` group is expanded
- **THEN** processes inside `Google Chrome` are listed by descending CPU, and the group order stays projects first, then Other
