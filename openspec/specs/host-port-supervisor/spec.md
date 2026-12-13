# host-port-supervisor Specification

## Purpose

Discovers active host TCP listening ports and process resource metrics, resolves root developer commands across parent-child process trees, classifies developer versus system noise ports, terminates process groups cleanly, and supervises relaunched host commands with an in-memory log buffer.

## Requirements

### Requirement: Discover active host TCP listeners with resource metrics
The system SHALL detect all listening TCP ports on the local host along with the owning process ID, executable name, working directory, CPU usage percentage, and resident memory footprint.

#### Scenario: Active Node.js server detected on port 3000
- **WHEN** a local host process listens on TCP port `3000`
- **THEN** the system lists `:3000` with its PID, process name, working directory, CPU percentage, and memory usage

#### Scenario: Adaptive sampling cadence based on UI visibility
- **WHEN** the menu bar popover is closed versus open
- **THEN** the system refreshes host port and resource metrics at a reduced background interval while closed and switches to a fast refresh interval while open

### Requirement: Resolve root command and process group across child worker trees
The system SHALL walk parent process relationships from a socket-owning child process up to its shell, terminal, IDE, or system boundary to identify the root developer command, working directory, and process group.

#### Scenario: Child worker binds port under package manager script
- **WHEN** `pnpm run dev` spawns a child `node` worker that binds TCP port `3000`
- **THEN** the system records `pnpm run dev` and its working directory as the root command associated with `:3000`

#### Scenario: Custom restart command override configured for workspace
- **WHEN** a user configures a pinned restart command override for a workspace
- **THEN** the system uses the configured command instead of the auto-detected process command when restarting ports in that workspace

### Requirement: Classify listening ports into workspace, unattached dev, and system noise tiers
The system SHALL categorize each host listening port into workspace-owned (Tier 1), unattached developer runtime/service (Tier 2), or macOS/desktop application noise (Tier 3).

#### Scenario: macOS ControlCenter listening on port 5000
- **WHEN** macOS `ControlCenter` listens on TCP port `5000` outside any indexed repository
- **THEN** the system classifies `:5000` as Tier 3 system noise so it is hidden from the primary developer port list by default

#### Scenario: Standalone Redis server running outside a repository
- **WHEN** `redis-server` listens on TCP port `6379` with a working directory outside any Git repository
- **THEN** the system classifies `:6379` as a Tier 2 unattached developer port

### Requirement: Terminate process group cleanly with escalation
The system SHALL terminate the entire target process group with a graceful termination signal first and escalate to a forced kill signal if the process group or port remains active after a grace timeout.

#### Scenario: Graceful termination succeeds within timeout
- **WHEN** a user triggers Kill on `:3000` owned by a `pnpm run dev` process tree
- **THEN** the system sends `SIGTERM` to the process group and all processes in the tree exit without requiring `SIGKILL`

#### Scenario: Unresponsive process escalated after grace period
- **WHEN** a user triggers Kill on a listening port whose process ignores `SIGTERM` beyond 3 seconds
- **THEN** the system sends `SIGKILL` to the process group and any remaining PID still holding the port until the port is released

### Requirement: Supervise relaunched host commands via user login shell with buffered logs
The system SHALL restart a host port by terminating its existing process group, waiting for port release, and launching the root command inside the user's login shell in the original working directory while retaining the latest 500 lines of combined output in memory.

#### Scenario: Supervised restart preserves version-manager PATH
- **WHEN** a user triggers Restart on a server whose runtime binary is managed by `nvm`, `mise`, or Homebrew in the user's login profile
- **THEN** the system stops the existing process group, relaunches the root command through the user's login shell in the workspace directory, and brings the server back up

#### Scenario: Supervised output bounded to 500 lines
- **WHEN** a supervised process emits more than 500 lines of standard output and standard error
- **THEN** the system retains the most recent 500 lines in memory and discards older lines
