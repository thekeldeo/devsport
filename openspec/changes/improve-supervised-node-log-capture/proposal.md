# Proposal

## Why

Porthole hides supervised Node and npm failures when a command writes only to stderr and exits before opening a port. The current stdout-only requirement excludes the diagnostic users need.

## What Changes

- Capture command stdout and stderr together from startup through exit.
- Show each emission once during live viewing and retained replay, preserving intentional repeats.
- Keep login chatter and secondary log sources out of supervised output. Preserve external process behavior.

## Capabilities

### New Capabilities

### Modified Capabilities

- `node-app-output` — expand supervised capture to both streams while retaining source isolation.

## Impact

ProcessSupervisor, CProcSupport spawn routing, ProcessLogService, console wording and regression tests. Existing retention limits and process-log-streaming contracts remain in place.
