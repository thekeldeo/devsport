# Proposal

## Why

The desktop console feels sluggish as soon as it opens on the reported Mac. Opening starts a process refresh even without a log selection, so measuring only live log throughput could miss the delay.

## What Changes

- Prioritize time from opening the console to a usable sidebar. Let users type, switch tabs and interact with available results while fresh inventory loads. Preserve the latest query, tab and target when results arrive.
- Compare first open with no selection, reopening with retained logs and opening a specific target from the menu bar. Measure first interaction, time to fresh results and main-thread stalls separately in equivalent release builds before and after changes.
- Profile inventory processing and sidebar updates alongside log subscription and rendering. Reduce redundant work during opening and subsequent refreshes where the trace shows delays.
- Check whether busy supervised processes make opening slower. Limit redundant UI updates while preserving log order, retention, search, structured content and tail controls.
- Keep broader search, buffer and renderer changes conditional on evidence that they contribute to the reported lag. Establish timing targets from baseline measurements.

## Capabilities

### New Capabilities

- `console-responsiveness` — Covers interaction during initial loading and refresh, including opening under active log traffic and retaining user input across asynchronous updates.

### Modified Capabilities

None. Existing category, filtering and target navigation rules remain unchanged.

## Impact

Likely areas include ProcessConsoleWindowView, RuntimeStore inventory and sidebar processing, and the ProcessSupervisor and ProcessLogService update paths. Add regression coverage for delayed refreshes, rapid reopen and active output. No new dependencies or storage changes are expected.
