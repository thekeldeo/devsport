# port-history Specification

## Purpose

Automatically records discovered listening ports into persistent history and renders a unified live-and-stopped History section below Saved Projects.

## Requirements

### Requirement: Auto-record non-systemNoise listening ports into persistent history
The system SHALL automatically record every newly discovered listening port whose tier is not `systemNoise` into persistent port history, capturing port, process name, command, working directory, Docker origin flag, `firstSeenAt`, and `lastSeenAt`.

#### Scenario: New developer port is recorded on discovery
- **WHEN** a new non-`systemNoise` listening port (such as `:5173` running `vite` in `~/code/demo`) appears during a port scan
- **THEN** the system adds a corresponding entry to persisted port history with `firstSeenAt` and `lastSeenAt` set to the discovery timestamp

#### Scenario: System noise ports are excluded from history
- **WHEN** a `systemNoise` port (such as `ControlCenter` or `rapportd`) is discovered during a port scan
- **THEN** the system does not record it in port history

### Requirement: Deduplicate and bound port history entries
The system SHALL deduplicate history entries by normalized `(workingDirectory, command, port)` so repeated sightings update `lastSeenAt` and metadata rather than creating duplicates, and SHALL bound total stored history entries by pruning the oldest items.

#### Scenario: Restarting the same dev server updates existing history entry
- **WHEN** a previously recorded dev server is stopped and later restarted with the same normalized working directory, command, and port
- **THEN** the existing history entry's `lastSeenAt` timestamp is updated and no duplicate history item is created

#### Scenario: History capacity limit prunes oldest entries
- **WHEN** recording a new history item causes stored history to exceed the configured maximum capacity
- **THEN** the system removes the entries with the oldest `lastSeenAt` timestamps to remain within the limit

### Requirement: Display saved projects first followed by unified history
The system SHALL display Saved Projects first in the menu bar popover, followed by a unified History section containing both live and stopped history items not already represented by a Saved Project, with live items sorted before stopped items and each group ordered by `lastSeenAt` descending.

#### Scenario: Saved projects appear above history items
- **WHEN** the user has at least one saved project and one unassociated history item
- **THEN** the popover renders the Saved Projects section above the History section

#### Scenario: Unified history avoids duplicating saved project processes
- **WHEN** a live or stopped port matches a process definition inside a Saved Project
- **THEN** that process is shown inside its Saved Project card and omitted from the History section

#### Scenario: Live history items sort above stopped history items
- **WHEN** the History section contains both currently running ports and stopped historical ports
- **THEN** running items appear before stopped items, with each group ordered by most recent `lastSeenAt`

### Requirement: Actions on history items
The system SHALL allow users to relaunch a stopped history item, stop/restart/inspect logs for a running history item, add a history item to a new or existing Saved Project, remove a single history item, or clear all stopped history items.

#### Scenario: Relaunch a stopped history item
- **WHEN** a user clicks "Run" on a stopped history item that has a recorded command and working directory
- **THEN** the system launches the process under supervision and transitions the row to running

#### Scenario: Promote a history item to a saved project
- **WHEN** a user selects "Add to Project" on a history item and chooses a target project (or "New Project")
- **THEN** the process definition is added to that Saved Project and no longer appears as a separate History item

#### Scenario: Clear stopped history
- **WHEN** a user triggers "Clear Stopped History"
- **THEN** all non-running history entries are removed while currently running entries remain visible
