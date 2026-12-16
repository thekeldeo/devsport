# Proposal

## Why

One Porthole fixture trial reported 317–319 ms to first display for targeted opening versus 184–189 ms for ordinary opening. Repeated measurements are needed to establish whether the gap persists and whether 200 ms is realistic.

## What Changes

- Compare matched openings and profile work up to first display.
- Reduce confirmed excess work while keeping the requested selection visible on first display and protecting log delivery and input latency.
- Report feasibility of a 200 ms median on the reference fixture.

## Capabilities

### New Capabilities

### Modified Capabilities

- `console-responsiveness` requires a correctly targeted first display for known targets during discovery.

## Impact

Porthole's ConsoleBenchmark, benchmark runner, RuntimeStore opening path and console views may be affected. No new dependencies or public API changes are planned.
