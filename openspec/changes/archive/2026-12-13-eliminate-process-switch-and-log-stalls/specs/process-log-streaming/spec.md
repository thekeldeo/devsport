# Spec Delta

## ADDED Requirements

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
