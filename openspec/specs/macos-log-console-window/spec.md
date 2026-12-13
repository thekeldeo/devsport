# macos-log-console-window Specification

## Purpose

Provides a full windowed macOS application experience (with Dock icon, app switcher presence, and window lifecycle alongside the menu bar item) centered on a split-view process browser and interactive log inspection console.

## Requirements

### Requirement: Run as a standard macOS application alongside the menu bar companion
The system SHALL operate as a full macOS application with a Dock icon, `Cmd+Tab` app switcher presence, and a primary resizable Process Log Console window, while keeping the menu bar status item active even when the console window is closed.

#### Scenario: Launching the application opens the Process Log Console window
- **WHEN** the user launches the application from Finder, Spotlight, or the Dock
- **THEN** the application appears in the macOS Dock and `Cmd+Tab` switcher and presents the Process Log Console window

#### Scenario: Closing the console window keeps the menu bar item running and Dock click reopens it
- **WHEN** the user closes the Process Log Console window and subsequently clicks the Dock icon
- **THEN** the application remains running in the menu bar when closed and reopens the Process Log Console window when the Dock icon is clicked

### Requirement: Browse processes and inspect live logs in a split-view console window
The system SHALL present a split-view console window containing a searchable process sidebar (showing PID, process name, CPU/memory summary, and port/source badges) and a detail log console displaying live log entries for the selected process or container.

#### Scenario: Selecting a process in the sidebar displays its metadata and live logs
- **WHEN** the user selects a process in the console sidebar
- **THEN** the detail pane displays a process header (PID, executable/command, working directory, CPU/memory, active log sources) and streams that process's logs below

### Requirement: Filter, pause, copy, and clear logs in the console viewer
The system SHALL allow users in the log console to filter displayed log entries by text query, log source, and minimum severity level, pause or resume live auto-scrolling, clear the current session buffer, and copy visible log lines to the clipboard.

#### Scenario: Filtering log entries by search text and error severity
- **WHEN** the user selects the Error severity filter and enters `"timeout"` in the log filter field
- **THEN** the console displays only log entries matching Error/Fault severity whose message or metadata contains `"timeout"`

#### Scenario: Pausing auto-scroll while inspecting earlier log lines
- **WHEN** the user toggles Pause Tail (or locks auto-scroll off) while new log entries arrive
- **THEN** new entries continue buffering in the background without jumping the scroll position until the user resumes live tailing

### Requirement: Deep-link from the menu bar popover to a process in the log console window
The system SHALL provide an action in the menu bar popover header to open the Process Log Console window and per-port/container actions that open and focus the console window directly on that process or container.

#### Scenario: Clicking Logs on a port row in the menu bar popover
- **WHEN** the user clicks the Logs action on any listening port or container service in the menu bar popover
- **THEN** the system activates the application, opens or focuses the Process Log Console window, and selects that process or container in the log viewer
