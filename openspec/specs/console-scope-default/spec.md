# console-scope-default Specification

## Purpose

Ensures the Process Log Console opens with the `Ports & Docker` scope selected by default so developers immediately see port-listening processes, supervised processes, and Docker containers.

## Requirements

### Requirement: Console defaults to Ports & Docker scope
The system SHALL initialize the Process Log Console scope to `Ports & Docker` (`.portsAndContainers`) by default so the sidebar initially shows only port-listening processes, supervised processes, and Docker containers.

#### Scenario: Fresh RuntimeStore initializes to Ports & Docker scope
- **WHEN** a new `RuntimeStore` is initialized
- **THEN** `consoleScope` is `.portsAndContainers` and non-port background processes are excluded from the console sidebar

#### Scenario: User can still switch to User or All scope
- **WHEN** the user switches `consoleScope` to `.user` or `.all` in the Process Log Console
- **THEN** the sidebar updates to show matching user or all system processes
