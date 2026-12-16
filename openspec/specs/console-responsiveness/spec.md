# console-responsiveness Specification

## Purpose

Keep the desktop console usable while process discovery and live log updates compete for resources.

## Requirements

### Requirement: Interactive console during discovery
The console SHALL accept sidebar input and display available results while the first inventory or a later refresh is pending.

#### Scenario: First open with slow discovery
- **WHEN** the user opens the console without a target and types in search while discovery is delayed
- **THEN** the typed text appears before discovery completes and the arriving Dev results respect that query

#### Scenario: Working with existing results
- **WHEN** a refresh is pending and the user switches tabs and selects an available item
- **THEN** the new tab and selection appear before refresh completion and remain active if the item is still present and matches the current filters

### Requirement: Current opening takes precedence
The console SHALL preserve the latest navigation intent when delayed results arrive across window lifetimes.

#### Scenario: Rapid reopen from the menu bar
- **WHEN** the user closes a host console during discovery and opens a Docker service from the menu bar before the old discovery finishes
- **THEN** the Docker tab and service remain selected and late host output cannot replace the new detail view

### Requirement: Responsive opening under log traffic
The console SHALL continue accepting input while retained and incoming logs are displayed, preserving ordered output within existing retention limits.

#### Scenario: Busy supervised process
- **WHEN** the user reopens a busy supervised target, pauses tailing and types in sidebar search while output continues
- **THEN** the query appears while output continues, the viewport stays on retained rows during pause, and resuming shows the latest buffered lines in order without duplicates

### Requirement: Sidebar and detail chrome isolated from live log output
The console sidebar and non-log detail headers SHALL NOT recompute Saved Project matching, runtime grouping, or process metadata solely because supervised processes emit new log lines while their process identity and lifecycle state are unchanged.

#### Scenario: Switching processes while multiple Saved Project services stream logs
- **WHEN** a multi-process Saved Project has multiple running supervised processes continuously emitting logs and the user switches selection between processes in the sidebar
- **THEN** the sidebar selection updates immediately and displays the newly selected process's logs without waiting on repeated sidebar layout recomputations or live log output ticks

#### Scenario: Process inventory refresh with an active multi-process Saved Project
- **WHEN** a periodic process inventory refresh completes while a multi-process Saved Project is running with listening ports and hundreds of system processes
- **THEN** the console computes Saved Project ownership and runtime grouping in bounded linear time without blocking interactive clicks or scrolling

### Requirement: Mounted log viewport preserved across target switches
The console SHALL preserve the active log viewport across target switches and temporary empty or attaching states instead of tearing down and recreating the viewport on every selection change.

#### Scenario: Rapidly switching between two logging processes
- **WHEN** the user switches from one running process with buffered logs to another running process
- **THEN** the log viewport remains mounted, resets its scroll and height state for the new session, and renders the new target's logs directly without an intermediate viewport teardown

### Requirement: Non-blocking detail header evaluation on selection change
Selecting a live host process SHALL derive relaunch eligibility and header metadata from cached process inventory state without performing synchronous system process-inspection calls on the UI thread.

#### Scenario: Selecting an unsupervised host process without a listening port
- **WHEN** the user selects a live host process that has no matched listening port
- **THEN** the detail header resolves command and relaunch availability from the current inventory snapshot without blocking UI event handling

### Requirement: Target selection on first display
When opening a known target, the console SHALL show the requested selection and Logs detail on first display without waiting for a pending inventory refresh or exposing another target's output.

#### Scenario: Open a known process during refresh
- **WHEN** a user opens a known process from the menu bar while discovery is delayed
- **THEN** the first visible console shows the correct tab, expanded group where applicable, selected process and its Logs detail
- **AND** search accepts input before discovery completes

#### Scenario: Reopen for a different busy target
- **WHEN** a user closes one target and opens another with retained and arriving output
- **THEN** only the new target's output appears from first display onward and retained and incoming lines appear in order without duplication within retention limits
