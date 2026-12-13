# Spec Delta

## Purpose

Adds responsive hover cursors and highlights, consistent right-click context menus and editing shortcuts, animated waiting and transition states, and recognizable runtime and database icons across the Menu Bar Popover and Process Console Window.

## ADDED Requirements

### Requirement: Hover highlights on interactive rows and controls
In both the Menu Bar Popover and the Process Console Window, interactive rows, clickable project or group headers, and interactive inline controls SHALL display a subtle hover highlight when the pointer is over them and clear the highlight when the pointer exits.

#### Scenario: Hovering over a Menu Bar Popover row highlights the row
- **WHEN** the user moves the pointer over a Saved Project header, Saved Process row, active/history port row, or Docker Compose stack row in the Menu Bar Popover
- **THEN** that row displays a subtle rounded hover background highlight without altering layout spacing, and removes the highlight when the pointer exits

#### Scenario: Hovering over Console sidebar headers and inline controls shows feedback
- **WHEN** the user moves the pointer over a Saved Project header, Workspaces/Other group header, or borderless/inline toolbar or row control in the Process Console Window
- **THEN** that header or control displays a subtle hover highlight while hovered and clears it when the pointer exits

### Requirement: Pointing-hand hover cursors on clickable rows and interactive controls
Clickable rows, clickable project or group headers, and interactive controls in the Menu Bar Popover and Process Console Window SHALL present a pointing-hand cursor while hovered and restore the default arrow cursor on pointer exit or view disappearance.

#### Scenario: Hovering over clickable controls and rows shows a pointing-hand cursor
- **WHEN** the user moves the pointer over an interactive button, menu trigger, disclosure toggle, checkbox, or clickable sidebar/header row
- **THEN** the cursor changes to a pointing hand while over the interactive element and returns to the default arrow cursor upon exiting

#### Scenario: Closing a window or popover resets any active hover cursor
- **WHEN** the user closes or dismisses the Menu Bar Popover or Process Console Window while the pointer is hovering over an interactive element
- **THEN** any active pointing-hand cursor is balanced and restored to the default arrow cursor without leaving a stuck cursor

### Requirement: Menu Bar Popover rows expose right-click context menus
Rows in the Menu Bar Popover SHALL provide right-click context menus offering context-appropriate lifecycle, log inspection, workspace launcher, history management, and editing actions.

#### Scenario: Right-clicking a Saved Project header in the Popover
- **WHEN** the user right-clicks a Saved Project header in the Menu Bar Popover
- **THEN** the context menu offers `Start All` (when any process is stopped), `Stop All` (when any process is running), and `Edit Project...`

#### Scenario: Right-clicking a Saved Process row in the Popover
- **WHEN** the user right-clicks a Saved Process row in the Menu Bar Popover
- **THEN** the context menu offers `Start` (when stopped) or `Restart` and `Stop` (when running), `Logs` (when running or retained logs exist), `Edit Process...`, `Edit Project...`, and `Reveal in Finder` / `Open in Editor` / `Open in Terminal` when a working directory is configured

#### Scenario: Right-clicking an active or history port row in the Popover
- **WHEN** the user right-clicks an active or stopped history port row in the Menu Bar Popover
- **THEN** the context menu offers `Logs` (when running), `Restart` and `Stop` (when running and not a Compose service) or `Run` (when stopped and relaunchable), workspace launcher actions when a working directory exists, and `Remove from History` when stopped and stored in history

#### Scenario: Right-clicking a Docker Compose stack row in the Popover
- **WHEN** the user right-clicks a Docker Compose stack row in the Menu Bar Popover
- **THEN** the context menu offers `Start` (when stopped) or `Restart` and `Stop` (when running or partial), `Logs` (or per-service log actions when multiple services exist), and workspace launcher actions when a working directory exists

### Requirement: Direct Edit Process and Edit Project shortcuts across Console and Popover
Both the Menu Bar Popover and the Process Console Window SHALL provide direct `Edit Process...` and `Edit Project...` actions that open the Process Console Window editor sheet scoped to the chosen process or full project.

#### Scenario: Editing a single Saved Process from Console or Popover
- **WHEN** the user right-clicks a Saved Process row in either the Process Console Window sidebar or the Menu Bar Popover and chooses `Edit Process...` (or clicks `Edit Process...` in the stopped Saved Process detail header)
- **THEN** the Process Console Window activates and opens the editor sheet in single-process editing mode pre-populated with that process's name, port, command, and working directory
- **AND** saving updates only that process in its owning Saved Project while preserving sibling processes

#### Scenario: Switching from single-process edit to full project edit
- **WHEN** the editor sheet is open in single-process editing mode and the user selects the option to edit the full project
- **THEN** the sheet transitions to full Saved Project editing mode showing the project name and all processes in that project

#### Scenario: Editing a full Saved Project from Popover or Console
- **WHEN** the user chooses `Edit Project...` from a Saved Project or Saved Process context menu in either surface
- **THEN** the Process Console Window activates and opens the Saved Project editor sheet pre-populated with all processes in that project

### Requirement: Animated starting, stopping, and transitioning states on process and stack rows
While a Saved Process, Saved Project, host/history process, or Docker Compose stack is starting, stopping, restarting, or transitioning, affected rows in the Menu Bar Popover and Process Console Window SHALL display an animated pulsing status indicator and an explicit transition label (`Starting...`, `Stopping...`, or `Updating...`).

#### Scenario: Starting or restarting a process displays an animated Starting state
- **WHEN** the user triggers Start, Run, or Restart on a Saved Process or history row (or Start All on a Saved Project)
- **THEN** affected non-running rows display a pulsing status indicator and `Starting...` status cue across the Popover and Console until startup settles

#### Scenario: Stopping a running process displays an animated Stopping state
- **WHEN** the user triggers Stop on a running Saved Process, host/history process, or Stop All on a Saved Project
- **THEN** affected running rows display a pulsing status indicator and `Stopping...` status cue across the Popover and Console until termination completes

#### Scenario: Compose stack action displays an animated Updating state
- **WHEN** a Docker Compose stack is performing Start, Stop, or Restart or reports a transitioning state
- **THEN** the Compose stack row displays an animated transitioning indicator and `Updating...` label until the action completes

### Requirement: Animated refresh indicator while inventory polling runs
Refresh controls in the Menu Bar Popover header and Process Console Window sidebar SHALL animate continuously whenever an inventory refresh is active and return smoothly to their resting appearance when the refresh completes.

#### Scenario: Manual or background refresh animates the refresh icon
- **WHEN** an inventory scan is triggered manually or by the background polling loop
- **THEN** the refresh button icon in the Menu Bar Popover and Process Console Window rotates smoothly while scanning is active and stops cleanly once the scan finishes

### Requirement: Loading feedback while attaching to a log stream
When the user selects a process or container in the Process Console Window whose log stream attachment and initial backfill are still in progress, the detail log pane SHALL display an animated loading indicator and attachment status message until entries arrive or attachment finishes.

#### Scenario: Selecting a process shows log stream attachment loading feedback
- **WHEN** the user selects a host process or Docker container whose log stream attachment or recent-log backfill is still executing
- **THEN** the detail log pane displays an animated loading indicator alongside `Attaching to log stream...`

#### Scenario: Attachment loading clears once entries arrive or stream finishes attaching
- **WHEN** initial log entries are published or stream attachment completes with no entries
- **THEN** the attachment loading indicator clears and transitions smoothly to the rendered log stream or the empty/status view

### Requirement: Recognizable runtime, package manager, tool, and database icons
The system SHALL classify commands, executables, process names, and container service names into recognizable visual icons for popular runtimes, package managers, dev tools, web servers, and databases, falling back cleanly to generic terminal, container, or application icons.

#### Scenario: Resolving runtime, package manager, and build tool commands
- **WHEN** a Saved Process, host process, or history row runs a command or binary matching `node`, `npm`, `pnpm`, `yarn`, `bun`, `deno`, `python` (`uvicorn`/`gunicorn`), `go`, `java` (`gradle`), `rust`/`cargo`, `ruby` (`rails`), `php`, `dotnet`, `vite`, `next`, `webpack`, or `esbuild`
- **THEN** rows and detail headers display the corresponding recognizable icon and semantic styling across the Menu Bar Popover and Process Console Window

#### Scenario: Resolving database, cache, storage, proxy, and container icons
- **WHEN** a host process, Saved Process, or Docker container service matches `postgres`, `mysql`/`mariadb`, `mongodb`, `redis`/`valkey`, `clickhouse`, `minio`, `docker`, `nginx`, `caddy`, or `traefik`
- **THEN** rows and detail headers display the corresponding database or infrastructure icon instead of a generic terminal or box symbol

#### Scenario: Unrecognized process or macOS application uses clean fallback icon
- **WHEN** a process or container does not match a known runtime, tool, or database pattern
- **THEN** the system displays a distinct generic fallback icon (terminal for CLI/dev processes, app window for `.app` desktop processes, or container box for containers) with accessible labels and clear contrast in Light Mode, Dark Mode, and grayscale
