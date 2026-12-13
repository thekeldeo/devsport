# Design

## Context

In `DevBar`'s initial Milestone 1 implementation (`RuntimeStore.swift` and `MenuBarPopoverView.swift`), `workspaceGroups` iterates exclusively over indexed `WorkspaceRepo` entries. Any running Docker Compose stack whose `com.docker.compose.project.working_dir` is not an indexed Git repository (e.g., `~/docker/local-infra`) is omitted from `workspaceGroups`, losing its stack `Start` / `Stop` / `Restart` controls while its container ports drop into a flat `Unattached Dev Ports` list with no folder header. See `proposal.md` for motivation and `specs/folder-runtime-grouping/spec.md` for behavioral requirements.

## Goals / Non-Goals

**Goals:**
- Unify Git worktrees and non-Git project directories under a single `FolderRuntimeGroup` projection in `RuntimeStore` without changing `PortProbe`, `ProcessSupervisor`, or `DockerComposeService` polling mechanics.
- Surface stack controls and attributed ports for non-Git Docker Compose projects alongside Git-backed workspaces.
- Provide one-click **Open in Finder** and **Open in Code Editor** actions (plus retaining compact **Terminal `>_`**) on every folder card header, while keeping root/system-daemon ports in a clean `Background Services` section.
- Keep existing `DevBarCore` unit tests passing while adding focused coverage for folder grouping and Finder reveal.

**Non-Goals:**
- Two-level nested tree hierarchies or splitting monorepo subdirectories (`apps/web` vs `apps/api`) into separate cards (Option 1 groups monorepo processes under the Git worktree root).
- Scanning non-Git arbitrary folders on disk when no live process or Compose stack is running in them (watched workspace roots continue indexing Git repos and their dormant Compose manifests via `FSEvents`).

## Decisions

### 1. Unified `FolderRuntimeGroup` Model in `RuntimeStore`
- **Choice**: Introduce `FolderRuntimeGroup` (`id: String` canonical folder path, `folderName: String`, `folderPath: String`, `displayPath: String` using `~` abbreviation, `repo: WorkspaceRepo?`, `worktree: WorktreeEntry?`, `ports: [ListeningPort]`, `composeStacks: [ComposeStack]`) exposed via `RuntimeStore.folderGroups`, plus `RuntimeStore.backgroundServicePorts: [ListeningPort]`.
- **Rationale**: Gives `MenuBarPopoverView` one uniform card model whether the folder is a Git worktree (`worktree != nil`, renders branch pill) or a plain directory (`worktree == nil`, renders folder name + `~/path` + ports + Compose stacks). Keeping `workspaceGroups` as a computed compatibility wrapper (or migrating callers cleanly) avoids breaking existing Milestone 1 tests.
- **Alternatives considered**:
  - *Separate UI sections for Git Workspaces vs Non-Git Folders*: Forces users to scan two different sections for local projects just because one directory lacks `.git`.

### 2. Folder Resolution & Background Service Path Rules
- **Choice**:
  ```text
  ListeningPort (tier != .systemNoise) / ComposeStack
          |
          +--> Has workspaceID matching a Git WorktreeEntry?
          |      YES --> Group key = worktree.path
          |
          +--> Candidate dir = stack.workingDirectory
          |                 ?? port.rootWorkingDirectory
          |                 ?? port.workingDirectory
          |    Is candidate dir a user/project folder (not nil, not `/`,
          |    and not under system daemon prefixes)?
          |      YES --> Group key = CanonicalPath.resolve(candidateDir)
          |
          +--> Otherwise --> `backgroundServicePorts`
  ```
  System/daemon directory prefixes excluded from folder cards: `"/"` (exact), `"/System"`, `"/Library"`, `"/usr"`, `"/bin"`, `"/sbin"`, `"/var"`, `"/private/var"`, `"/opt/homebrew/var"`, `"/usr/local/var"`, `"/etc"`, and `"/private/etc"` (non-Git folders under `/Users/...` and `/Volumes/...` always qualify as project folders).
- **Rationale**: Prevents meaningless folder cards like `/` with an `[Editor]` button when a global Homebrew `redis-server` or `ollama` daemon runs with `cwd = /` or `/opt/homebrew/var/db/redis`, while ensuring every real folder in `~` or `/Volumes` gets a card.
- **Alternatives considered**:
  - *Grouping literally every `cwd` including `/`*: Creates a `/` folder card where clicking `[Editor]` attempts to open the entire macOS root filesystem in VS Code/Cursor.

### 3. Finder Reveal Integration on `ExternalToolLaunching`
- **Choice**: Add `func revealInFinder(directoryPath: String) throws` to `ExternalToolLaunching` (with a default protocol extension or implementation on `ExternalToolService` using `NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: resolvedPath)` and `/usr/bin/open <resolvedPath>` fallback, plus `ExternalToolService.buildFinderOpenSpec(directoryPath:)` returning `LaunchCommandSpec(executable: "/usr/bin/open", arguments: [normalizedDir])` for deterministic unit testing) and expose `openInFinder(folderPath: String)` on `RuntimeStore`.
- **Rationale**: `NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath:)` opens the folder itself directly in Finder without launching executable files, and keeping it on `ExternalToolLaunching` lets unit tests spy on Finder invocations without opening GUI windows.
- **Alternatives considered**:
  - *Calling `NSWorkspace` directly inside SwiftUI button closures*: Untestable in `DevBarCoreTests` and bypasses `RuntimeStore.lastErrorMessage` error reporting.

### 4. Folder Header Action Bar (`Finder`, `Editor`, `>_`)
- **Choice**: Each folder card header displays:
  - Folder icon + bold `folderName` + optional Git branch pill (`worktree.branch`) on the top line, with monospaced secondary `displayPath` (`~/...`) underneath.
  - Compact action buttons on the trailing edge: **Finder** (`folder` icon / `"Finder"`), **Code Editor** (`chevron.left.forwardslash.chevron.right` / `"Editor"` calling `openInIDE`), and **Terminal** (`>_` calling `openInTerminal`).
- **Rationale**: Directly fulfills the user's request for per-folder Finder and Code Editor buttons while preserving one-click Terminal access from Milestone 1 without cluttering the 440pt popover width.

## Risks / Trade-offs

- **[Temporary paths in unit tests live under `/var/folders/...`]** -> Check Git worktree membership *before* system-prefix filtering, and allow paths inside `FileManager.default.temporaryDirectory` (when testing non-Git folders in `NSTemporaryDirectory()`) or allow injectable system-prefix checks so tests in `/var/folders/...` behave identically to `~/...` folders.
- **[Multiple Compose stacks in the same folder]** -> `FolderRuntimeGroup.composeStacks` holds an array `[ComposeStack]`, so multiple Compose projects in one directory render cleanly inside the same folder card.
