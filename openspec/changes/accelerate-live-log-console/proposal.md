# Proposal

## Why

DevBar improved console opening, yet a full rolling buffer still makes a small append rebuild retained history and an active search can scan it again. The console needs predictable input, scrolling and tail visibility during sustained builds, searches and multi-service bursts.

## What Changes

- Measure live interaction and capture latency at capacity alongside opening time. Pursue 100× faster warm match navigation and report actual time and work ratios separately.
- Batch source reads, make retained output incremental and give the UI a bounded path to the newest consistent state.
- Move search and structured text processing off the main actor. Reuse results for navigation, highlighting and export.
- Replace the desktop log list with a reusable AppKit viewport behind the existing SwiftUI controls, subject to paired performance and feature checks. Keep paused reading stable through eviction and keep the drawer following at capacity.
- Preserve source rules, retention, full messages, selection, accessibility, copy and AI handoff.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `console-responsiveness` extends opening guarantees to sustained live interaction, rolling retention, search and catch-up.

## Impact

DevBarCore logging, supervisor, Docker adapter, RuntimeStore and export preparation, DevBarApp console, drawer, traces, release harness and tests. Internal delivery and rendering interfaces change. No new packages, persistence changes or external terminal access.
