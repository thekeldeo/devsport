# Proposal

## Why

Currently `DevBar` only creates grouped cards for ports and Docker Compose stacks that match an indexed Git repository; any server or Compose stack running inside a non-Git folder (or an unindexed Compose `working_dir`) loses its stack controls and drops its ports into a flat `"Unattached Dev Ports"` bucket with no folder context or quick-open actions. Grouping items by their owning project folder—with direct **Open in Finder** and **Open in Code Editor** buttons on every folder header—makes every local project immediately identifiable and actionable from the menu bar.

## What Changes

- Group all non-noise developer ports and Docker Compose stacks into **Project Folder Cards** (Option 1):
  - Items inside an indexed or dynamically discovered Git repository/worktree group under that **worktree root folder** (preserving the Git branch badge).
  - Items running inside a non-Git project directory (such as a standalone `~/docker/local-infra` Compose stack or scratch project folder) group under that **working directory folder**, surfacing both their ports and stack-level `Start` / `Stop` / `Restart` controls instead of dropping them into a flat unattached list.
  - Items with no project directory or running from root/system daemon paths (`/`, `/opt/homebrew/var`, `/usr/local/var`, `/var`, `/private/var`, `/System`, `/Library`, `/usr`, `/bin`, `/sbin`) group into a **Background Services** section without folder-open actions.
- Display the folder basename and abbreviated `~/...` path on each folder card header so folders with identical basenames remain distinct.
- Add an **Open in Finder** button and an **Open in Code Editor** button on every folder card header (retaining the compact **Open in Terminal (`>_`)** button alongside them).
- Extend `ExternalToolLaunching` / `RuntimeStore` with Finder folder reveal support (`openInFinder(folderPath:)`).
- *Note on in-flight specs*: This refines the `workspaceGroups` + `Unattached Dev Ports` presentation introduced in unarchived change `milestone-1-menubar-runtime` so non-Git folders also receive first-class cards while true daemon/root listeners remain in `Background Services`.

## Capabilities

### New Capabilities
- `folder-runtime-grouping`: Resolves active developer ports and Docker Compose stacks into project folder groups (spanning both Git worktrees and non-Git project directories) versus background services, and exposes per-folder Finder and code editor quick-open actions in the menu bar popover.

### Modified Capabilities
<!-- None in openspec/specs/ yet (milestone-1-menubar-runtime has not been archived to main specs). -->

## Impact

- **`DevBarCore`**:
  - `Sources/DevBarCore/Store/RuntimeStore.swift`: Introduce `FolderRuntimeGroup` projection unifying Git worktree groups and non-Git folder groups (including unindexed `activeComposeStacks`), separate `backgroundServicePorts` for root/daemon paths, and add `openInFinder(folderPath:)`.
  - `Sources/DevBarCore/Tools/ExternalToolService.swift`: Add `revealInFinder(directoryPath:)` on `ExternalToolLaunching` and `ExternalToolService` using `NSWorkspace` / `/usr/bin/open`.
- **`DevBarApp`**:
  - `Sources/DevBarApp/Views/MenuBarPopoverView.swift`: Render unified folder cards with `~/...` path subtitle, optional Git branch badge, `[Finder]`, `[Editor]`, and `[>_]` header buttons, plus the `Background Services` section.
- **`DevBarCoreTests`**:
  - Unit tests covering Git worktree + non-Git Compose/process folder grouping, root/daemon background classification, and Finder/Editor launch actions.
