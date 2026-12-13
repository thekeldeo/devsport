# process-log-streaming Specification

## Purpose

Resolves, backfills, and live-streams logs for any selected macOS process or Docker container across macOS Unified Logging, open disk log files, DevBar-supervised standard streams, and container runtime logs while surfacing external TTY stream boundaries.

## Requirements

### Requirement: Stream macOS Unified Logs for any selected process ID
The system SHALL retrieve recent historical macOS Unified Log entries and continuously stream live entries matching a selected process's PID, capturing each entry's timestamp, severity level (`Default`, `Info`, `Debug`, `Error`, or `Fault`), optional subsystem/category, and formatted message text.

#### Scenario: Viewing unified logs for an arbitrary macOS application or daemon
- **WHEN** the user selects any running macOS process by PID in the console
- **THEN** the system loads recent Unified Log entries emitted by that PID and appends new Unified Log entries in real time with their timestamp and severity level

#### Scenario: Gracefully reporting when Unified Log access fails or returns no entries
- **WHEN** the macOS Unified Log tool cannot read entries or the selected PID has emitted no Unified Log messages
- **THEN** the system displays a clear non-crashing status indicator explaining that no Unified Log messages were recorded (or why access was unavailable) while keeping other available log sources active

### Requirement: Tail readable disk log files held open by a selected process
The system SHALL read the trailing lines of any readable regular file attached to a selected process's `stdout`, `stderr`, or open `.log` file descriptors and live-tail newly appended lines while that process remains selected.

#### Scenario: Tailing a daemon or background worker writing to a log file
- **WHEN** the user selects a process whose `stdout` or open file descriptor points to a readable file such as `/tmp/service.log`
- **THEN** the system loads the trailing lines of `/tmp/service.log` and streams subsequent lines into the log console as they are written to disk

### Requirement: Stream supervised process output and Docker container logs
The system SHALL stream buffered and live `stdout`/`stderr` lines for processes launched or restarted under supervision, and SHALL stream recent and live container logs when a Docker container or container-backed port is selected.

#### Scenario: Inspecting logs of a process supervised in-app
- **WHEN** the user selects a process that was launched or restarted under in-app supervision
- **THEN** the system immediately displays its buffered standard output/error lines and appends newly emitted lines in real time

#### Scenario: Inspecting logs of a Docker container service
- **WHEN** the user selects a running or stopped Docker Compose service container
- **THEN** the system fetches recent container log lines and streams live container output as the container runs

### Requirement: Surface external terminal TTY limitation and offer supervised relaunch
The system SHALL detect when an unsupervised process's `stdout`/`stderr` streams are attached to an external terminal TTY (`/dev/ttys*`) and SHALL display an informational notice identifying that TTY device, offering a one-click supervised relaunch when a restart command is known.

#### Scenario: Selecting a dev server started in an external terminal
- **WHEN** the user selects a user-owned process started in an external terminal whose `FD 1`/`FD 2` point to `/dev/ttys004`
- **THEN** the console continues streaming any Unified Logs for that PID while showing a banner noting that standard output is attached to `/dev/ttys004` alongside an action to relaunch the command under supervision to capture live stdout

### Requirement: Bound retained log entries and normalize ANSI sequences
The system SHALL cap retained log entries per active session using a bounded ring buffer and SHALL strip raw terminal ANSI CSI control sequences from displayed log text so output remains readable and memory-bounded during high-throughput logging.

#### Scenario: High-volume log stream exceeding retention capacity
- **WHEN** a selected process emits more log lines than the session buffer capacity (for example, over 5,000 entries)
- **THEN** the system evicts the oldest entries first so memory usage stays bounded without dropping newest live entries

#### Scenario: Stripping ANSI color escape codes from CLI process output
- **WHEN** a supervised process or container emits lines containing ANSI escape sequences such as `\u001B[32mREADY\u001B[0m`
- **THEN** the log entry exposes clean readable text `READY` without raw control characters

### Requirement: Immediate supervised log seeding on target switch
When the user switches to a running supervised process that already has buffered output, the system SHALL seed and publish those buffered log entries immediately without first publishing an empty attaching state or waiting on open file descriptor inspection.

#### Scenario: Switching between two supervised shell-script services
- **WHEN** the user switches from one supervised shell-script process to another supervised shell-script process that has buffered output
- **THEN** the second process's buffered log entries appear immediately without flashing an empty attaching state or waiting for file descriptor inspection to finish

#### Scenario: Live supervised output arrives while switching targets
- **WHEN** a supervised process emits new lines during or immediately after a target switch
- **THEN** newly emitted lines append in order after the seeded buffer without duplicating or dropping lines

### Requirement: Non-blocking Unified Log backfill for external host processes
When an unsupervised host process requires macOS Unified Log streaming, the system SHALL publish descriptor inspection results and external terminal notices as soon as inspection completes and start live streaming without blocking attach responsiveness behind historical Unified Log queries.

#### Scenario: Selecting an external host process attached to a terminal TTY
- **WHEN** the user selects an unsupervised host process whose standard output is attached to an external terminal TTY
- **THEN** the external terminal notice and relaunch action appear as soon as descriptor inspection finishes, while any historical Unified Log backfill completes asynchronously without delaying subsequent target switches
