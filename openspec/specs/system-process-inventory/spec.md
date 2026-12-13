# system-process-inventory Specification

## Purpose

Enumerates and tracks all running macOS processes across the machine, resolving process metadata, CPU and memory usage, ownership, bound TCP ports, and open standard-stream or log file descriptors so any running process can be discovered and inspected.

## Requirements

### Requirement: Enumerate all running macOS processes on the machine
The system SHALL enumerate all active processes running on the macOS host—including processes without listening TCP ports—capturing each process's PID, parent PID, process group ID, numeric user ID, display name, executable path, command line, working directory, CPU percentage, resident memory bytes, and any bound TCP listening ports.

#### Scenario: Discovering non-network user and system processes alongside port listeners
- **WHEN** the process inventory refreshes while `Finder` (no open TCP port), `WindowServer` (system UID), and a local `node` server on `:3000` are running
- **THEN** the inventory includes entries for `Finder`, `WindowServer`, and `node` with their respective PIDs, UIDs, CPU/memory metrics, and associates port `3000` with the `node` process

#### Scenario: Handling processes owned by other users with restricted inspection fields
- **WHEN** a root-owned or system daemon process is active whose working directory or command-line arguments are restricted by macOS kernel permissions
- **THEN** the system still includes the process in the inventory using its accessible PID, UID, process name, and executable path rather than omitting it

### Requirement: Filter and sort the machine-wide process inventory
The system SHALL allow filtering the process inventory by scope (all processes, current-user processes, or developer ports and containers) and by free-text query matching PID, process name, command line, working directory, or listening port number.

#### Scenario: Filtering to current-user processes
- **WHEN** the user selects the current-user scope filter
- **THEN** the process list displays only processes whose UID matches the current macOS user (plus user-associated containers) and excludes root/system-UID daemons

#### Scenario: Searching by PID or process name
- **WHEN** the user enters `"4821"` or `"postgres"` into the process search field
- **THEN** the process list narrows to processes whose PID, name, command line, or path matches the query case-insensitively

### Requirement: Inspect open output and log file descriptors for a selected process
The system SHALL inspect accessible open file descriptors of a selected process to classify `stdout` (`FD 1`) and `stderr` (`FD 2`) targets (regular disk file, terminal TTY device, pipe/socket, or `/dev/null`) and discover readable `.log` files currently held open by that process.

#### Scenario: Process redirecting stdout or opening a log file on disk
- **WHEN** a running process has `FD 1` directed to `/tmp/worker.out` and an open file descriptor to `~/Library/Logs/MyApp/app.log`
- **THEN** the system identifies both `/tmp/worker.out` and `~/Library/Logs/MyApp/app.log` as readable file log targets for that process

#### Scenario: Process attached to an interactive external terminal TTY
- **WHEN** a running process launched in an external terminal has `FD 1` and `FD 2` attached to `/dev/ttys004` with no disk log file descriptors
- **THEN** the system classifies its standard streams as attached to external terminal `/dev/ttys004`
