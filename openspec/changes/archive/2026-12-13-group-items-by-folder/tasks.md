# Tasks

## 1. Folder Grouping & Finder Action in `DevBarCore`

- [x] 1.1 Add `revealInFinder(directoryPath:)` and `buildFinderOpenSpec(directoryPath:)` to `ExternalToolLaunching` / `ExternalToolService`, wire `openInFinder(folderPath:)` on `RuntimeStore`, and verify unit tests in `ExternalToolServiceTests` cover Finder launch spec construction and spy invocation via `./scripts/run-tests.sh`
- [x] 1.2 Implement `FolderRuntimeGroup`, `folderGroups` (grouping both Git worktree items and non-Git project/Compose folder items with `~`-abbreviated `displayPath`), and `backgroundServicePorts` (excluding `/` and system-daemon directories from folder cards) on `RuntimeStore`, and verify unit tests cover Git worktrees, non-Git Compose stacks/processes, and daemon background classification via `./scripts/run-tests.sh`

## 2. Menu Bar Popover Folder Cards & Bundle Verification

- [x] 2.1 Update `MenuBarPopoverView` to render `store.folderGroups` cards (displaying folder name, abbreviated `~/...` path, optional Git branch badge, `Finder` + `Editor` + `>_` header buttons, ports, and Compose stack controls) and the `Background Services` section (plus search filtering across folder names and paths), and verify `./scripts/bundle-app.sh` and `./scripts/run-tests.sh` succeed without errors
