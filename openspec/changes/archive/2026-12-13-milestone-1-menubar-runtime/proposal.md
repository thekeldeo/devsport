# Proposal

## Why

Managing local development runtimes on macOS requires juggling `lsof`, `kill`, `docker ps`, and multiple terminal tabs just to see which repository or Git worktree owns `:3000` or `:5432`, free up stuck ports, or toggle a Docker Compose stack. Milestone 1 establishes **DevBar**, a lightweight native SwiftUI menu bar app grounded in a shared repository/worktree index that gives instant visibility and one-click control over local dev ports, processes, and Compose stacks without draining battery.

## What Changes

- Create a native, non-sandboxed macOS 14+ SwiftUI menu bar application (`DevBar`) with a `MenuBarExtra` window-style popover and a lightweight Settings window (deferring a full dashboard window, Git worktree creation/cleanup, and `.env`/Keychain management to Milestones 2 and 3).
- Build a shared, read-only Git repository and worktree index watching user-configured workspace folders (plus live process working directories) to attribute ports, branches, and dormant `compose.yaml` / `docker-compose.yml` stacks to their owning repo/worktree.
- Implement low-overhead host port and process discovery with native macOS `libproc` APIs, walking parent PIDs (`ppid`) to identify root dev commands and process groups, classifying ports into three tiers (workspace-owned, unattached dev, and collapsed macOS/app noise), and providing graceful process-group kill plus supervised login-shell relaunch with an in-memory 500-line log ring buffer.
- Implement real-time Docker Compose stack discovery and stack-level lifecycle controls (`Start`, `Stop`, `Restart`), cross-referencing container Compose labels so VM-proxied ports on Docker Desktop, OrbStack, or Colima group under their owning repository alongside host processes.
- Provide one-click handoff to open any indexed repository/worktree in the user's preferred IDE or Terminal.

## Capabilities

### New Capabilities
- `workspace-repo-index`: Discovers and indexes local Git repositories, read-only worktrees/branches, and Docker Compose manifests from watched workspace folders and active runtime paths.
- `host-port-supervisor`: Probes listening TCP ports and process CPU/memory metrics, resolves parent root commands and process groups, filters system port noise, kills process trees, and supervises relaunched host commands with buffered log capture.
- `compose-stack-control`: Tracks container runtime state and Compose project labels in real time, attributes published container ports to repositories, and executes stack-level `up`, `stop`, and `restart` actions.
- `menubar-runtime-ui`: Renders the grouped menu bar popover, inline log viewer, IDE/Terminal handoff actions, and Settings window for watched folders, preferred external tools, and login launch.

### Modified Capabilities
<!-- None: initial project milestone -->

## Impact

- **New codebase**: Swift Package / Xcode macOS target (`macOS 14+`, Swift 6 / SwiftUI `@Observable`, `MenuBarExtra`, `ServiceManagement`).
- **System & CLI integrations**: macOS `libproc` (`<libproc.h>`) and `FSEvents` (`CoreServices`), `git` CLI (`worktree list --porcelain`), `docker` / `docker compose` CLI (`events`, `ps`, `compose up/stop/restart`), user login shell (`$SHELL -lic`), and macOS `NSWorkspace` for opening IDEs and Terminals.
- **Scope boundary**: Milestones 2 (Git Worktree lifecycle management) and 3 (`.env` drift detection, profiles, and macOS Keychain vault) are intentionally out of scope for this change; `workspace-repo-index` and `host-port-supervisor` establish the shared foundation they will later extend.
