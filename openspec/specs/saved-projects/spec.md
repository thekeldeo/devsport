# saved-projects Specification

## Purpose

Defines in-app `mprocs`-style saved projects for grouping, persisting, supervising, and importing/exporting multi-process local development setups.

## Requirements

### Requirement: Create, edit, and delete saved projects
The system SHALL allow users to create, rename, edit, and delete saved projects, where each saved project has a display name and an ordered list of process definitions (`name`, `command`, `workingDirectory`, optional expected `port`, and `startByDefault`).

#### Scenario: Create a saved project manually with multi-folder processes
- **WHEN** a user creates a new saved project named "My SaaS" containing a frontend process in `~/code/web` and a backend process in `~/code/api`
- **THEN** the system persists the saved project and displays it in the Saved Projects section with both process definitions

#### Scenario: Save an active folder group as a project
- **WHEN** a user triggers "Save as Project" on a live project or history entry
- **THEN** the system creates a new saved project pre-populated with the entry's name, command, working directory, and port

#### Scenario: Delete a saved project
- **WHEN** a user deletes an existing saved project
- **THEN** the system removes the project from persisted preferences without terminating unrelated external processes unless requested

### Requirement: Persist saved projects across restarts
The system SHALL persist all saved projects in local preferences storage and restore them on application launch.

#### Scenario: Saved projects survive app restart
- **WHEN** a user saves a project, quits DevBar, and relaunches DevBar
- **THEN** the saved project and all of its process definitions are restored in the Saved Projects section

### Requirement: Batch and per-process supervision for saved projects
The system SHALL allow users to start all start-by-default processes, stop all running processes, or start, stop, restart, and view logs for individual processes within a saved project.

#### Scenario: Start all stopped processes in a saved project
- **WHEN** a user clicks "Start All" on a saved project containing both `startByDefault = true` and `startByDefault = false` stopped processes
- **THEN** the system launches only the non-running processes whose `startByDefault` is `true` in their configured working directories and leaves `startByDefault = false` processes stopped

#### Scenario: Manually start a service with start-by-default disabled
- **WHEN** a user clicks "Start" on an individual stopped process whose `startByDefault` is `false`
- **THEN** the system launches that process normally

#### Scenario: Stop all running processes in a saved project
- **WHEN** a user clicks "Stop All" on a saved project with running processes
- **THEN** the system terminates all running processes associated with that saved project

#### Scenario: Start, restart, or inspect logs for a single process
- **WHEN** a user clicks "Start", "Restart", "Stop", or "Logs" on a single process row inside a saved project
- **THEN** the system performs that lifecycle or log-inspection action for only that process

### Requirement: Match live running processes to saved project entries
The system SHALL match live listening ports and active supervised processes to saved project process definitions so each saved process displays live running status, metrics, or stopped status without duplicating entries.

#### Scenario: Externally started process matches a saved project entry
- **WHEN** a user starts a dev server in an external terminal whose normalized working directory and port (or command) match a saved project process definition
- **THEN** the saved project row shows the process as running with its live PID, port, and controls

### Requirement: Optional Porthole attribution header on exported mprocs.yaml
When `includeExportAttribution` is enabled (the default, toggleable in Settings), exporting a saved project to `mprocs.yaml` SHALL prepend a valid YAML comment header (`# Generated with Porthole (https://porthole.app) — open in Porthole for 1-click Start All`) before `procs:`, and when disabled SHALL omit the attribution header while producing valid, re-importable `mprocs.yaml` in both modes.

#### Scenario: Exporting mprocs.yaml with attribution enabled by default
- **WHEN** a user exports a saved project to `mprocs.yaml` with default preferences
- **THEN** the exported YAML begins with `# Generated with Porthole (https://porthole.app) — open in Porthole for 1-click Start All`, remains valid `mprocs.yaml`, and re-imports cleanly into Porthole

#### Scenario: Exporting mprocs.yaml with export attribution disabled in Settings
- **WHEN** the user disables export attribution in Settings and exports a saved project to `mprocs.yaml`
- **THEN** the exported YAML starts directly with `procs:` without the Porthole attribution comment

### Requirement: Import saved project scripts from package.json
The system SHALL allow importing a saved project from a `package.json` file by reading its `scripts` map, pre-selecting common run scripts (`dev`, `start`, `serve`, `watch`, `preview`, `develop`) by default, and allowing the user to enable or disable individual scripts before creating the saved project.

#### Scenario: Import package.json with common dev and utility scripts
- **WHEN** a user selects a `package.json` containing `dev`, `start`, `build`, and `test` scripts
- **THEN** the import preview pre-enables `dev` and `start`, leaves `build` and `test` disabled by default, and creates a saved project containing only the scripts the user kept enabled

#### Scenario: User disables an auto-enabled script before importing
- **WHEN** a user unchecks `start` in the `package.json` import preview and confirms import
- **THEN** the created saved project omits `start` and includes only the remaining checked scripts with their working directory set to the `package.json` parent folder

#### Scenario: Package manager command formatting
- **WHEN** a user imports scripts from a `package.json` whose directory contains no alternative lockfile or `packageManager` override
- **THEN** each imported script uses `npm run <script>` as its command (or the detected package manager's run command when a `pnpm-lock.yaml`, `yarn.lock`, or `bun.lock` / `bun.lockb` lockfile is present)

### Requirement: Per-service start-by-default option
The system SHALL store a `startByDefault` boolean on each saved project process definition (defaulting to `true`) and allow toggling it in the saved project editor.

#### Scenario: Existing saved projects default to start by default
- **WHEN** the system loads a previously persisted saved project that does not contain a `startByDefault` field
- **THEN** every process in that project decodes with `startByDefault` set to `true`

#### Scenario: Disable start-by-default for a service
- **WHEN** a user disables "Start by default" on a process in the Saved Project editor and saves
- **THEN** the system persists `startByDefault = false` for that process

### Requirement: Saved project JSON export and import
The system SHALL support exporting a saved project to Porthole JSON format and importing a saved project from either a Porthole JSON file or a legacy `mprocs.yaml` file.

#### Scenario: Export a saved project to JSON
- **WHEN** a user exports a saved project
- **THEN** the system writes a valid JSON file containing the project `name` and its `processes` (`name`, `command`, `workingDirectory`, optional `port`, and `startByDefault`)

#### Scenario: Import a saved project from JSON
- **WHEN** a user selects a Porthole JSON project file to import
- **THEN** the system creates a saved project preserving each process's `name`, `command`, `workingDirectory` (resolving relative paths against the JSON file's parent directory), optional `port`, and `startByDefault`

#### Scenario: Import a legacy mprocs.yaml file
- **WHEN** a user selects an `mprocs.yaml` file containing a `procs` map with `shell` or `cmd` and optional relative `cwd`
- **THEN** the system creates a saved project with one process definition per entry and resolves relative `cwd` paths against the `mprocs.yaml` parent directory

### Requirement: Quit notice when Porthole-managed processes are running
The system SHALL warn the user before quitting when Porthole has active supervised processes, informing them that quitting will also stop all processes started by Porthole, and SHALL stop those processes before terminating if the user confirms.

#### Scenario: Quitting while Porthole-managed processes are running
- **WHEN** the user triggers Quit while one or more Porthole-supervised processes are running
- **THEN** the system displays a confirmation alert stating that quitting Porthole will also stop those running processes, cancels termination if the user chooses Cancel, and stops all supervised processes before exiting if the user confirms

#### Scenario: Quitting when no Porthole-managed processes are running
- **WHEN** the user triggers Quit while no Porthole-supervised processes are running
- **THEN** the system terminates immediately without showing a confirmation alert
