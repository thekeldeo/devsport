# Spec Delta

## ADDED Requirements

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
