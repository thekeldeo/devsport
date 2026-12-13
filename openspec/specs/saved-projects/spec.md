# saved-projects Specification

## Purpose

Defines in-app `mprocs`-style saved projects for grouping, persisting, supervising, and importing/exporting multi-process local development setups.

## Requirements

### Requirement: Create, edit, and delete saved projects
The system SHALL allow users to create, rename, edit, and delete saved projects, where each saved project has a display name and an ordered list of process definitions (`name`, `command`, `workingDirectory`, and optional expected `port`).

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
The system SHALL allow users to start all processes, stop all running processes, or start, stop, restart, and view logs for individual processes within a saved project.

#### Scenario: Start all stopped processes in a saved project
- **WHEN** a user clicks "Start All" on a saved project with stopped processes
- **THEN** the system launches each non-running process definition in its configured working directory using its configured command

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

### Requirement: Optional mprocs.yaml import and export
The system SHALL support importing a saved project from an `mprocs.yaml` file and exporting a saved project to `mprocs.yaml` format using the `procs.<name>.{shell, cmd, cwd}` schema.

#### Scenario: Import an mprocs.yaml file
- **WHEN** a user selects an `mprocs.yaml` file containing a `procs` map with `shell` or `cmd` and optional relative `cwd`
- **THEN** the system creates a saved project with one process definition per entry and resolves relative `cwd` paths against the `mprocs.yaml` parent directory

#### Scenario: Export a saved project to mprocs.yaml
- **WHEN** a user exports a saved project to `mprocs.yaml`
- **THEN** the system writes valid YAML containing a `procs` map with each process's `shell` command and `cwd` working directory
