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
