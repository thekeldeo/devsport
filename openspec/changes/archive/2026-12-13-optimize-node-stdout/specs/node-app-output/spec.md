## Purpose
Keep Node and npm app output readable while builds produce bursts of log lines.

## ADDED Requirements

### Requirement: Node and npm source isolation
DevBar SHALL display only captured stdout for Node/npm targets, including retained output.

#### Scenario: Multiple sources available
- **WHEN** a supervised npm command emits stdout and stderr and has system and file logs
- **THEN** only stdout appears during live viewing and on reopen

#### Scenario: External terminal
- **WHEN** stdout is unavailable for a Node process
- **THEN** DevBar explains the limitation without substituting unrelated logs

### Requirement: Burst delivery
DevBar SHALL coalesce live updates while retaining the latest lines in order within existing limits.

#### Scenario: Large build
- **WHEN** thousands of numbered lines arrive in rapid succession
- **THEN** the viewer receives batched updates and the final retained tail has no gaps or duplicates
