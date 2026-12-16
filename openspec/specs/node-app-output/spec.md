## Purpose
Keep Node and npm app output readable while builds produce bursts of log lines.

## Requirements

### Requirement: Node and npm source isolation
Porthole SHALL display supervised Node and npm command stdout and stderr exclusively from supervisor capture, once per emission in capture order in each live or reopened view within existing retention limits. External Node and npm targets SHALL retain their stdout-only policy.

#### Scenario: Multiple sources available
- **WHEN** supervised npm emits stdout and stderr while login scripts, system logs and files also produce output
- **THEN** only the command's two streams appear live and on reopen

#### Scenario: Failure before discovery
- **WHEN** Node or npm writes a diagnostic to stderr without a trailing newline and exits unsuccessfully before binding a port or attaching a viewer
- **THEN** the exited run retains the diagnostic once and opening its console shows it once

#### Scenario: Replay to live handoff
- **WHEN** the same message is written once before subscription and once after subscription on the other stream
- **THEN** the viewer shows exactly two copies and reopening shows exactly two copies

#### Scenario: External terminal
- **WHEN** stdout is unavailable for an external Node process
- **THEN** Porthole explains the limitation without substituting unrelated logs

### Requirement: Burst delivery
DevBar SHALL coalesce live updates while retaining the latest lines in order within existing limits.

#### Scenario: Large build
- **WHEN** thousands of numbered lines arrive in rapid succession
- **THEN** the viewer receives batched updates and the final retained tail has no gaps or duplicates
