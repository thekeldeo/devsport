# Spec Delta

## Purpose

Adds multi-service timing delta indicators, surrounding-line context capture from the live stream, and jump-to-source navigation between Console Notes and the live Logs tab.

## ADDED Requirements

### Requirement: Elapsed timestamp deltas and baseline anchor
The Console **Notes** tab SHALL display elapsed time deltas between consecutive log-captured notes and allow pinning any note as a baseline anchor so all other notes show their signed offset relative to that anchor.

#### Scenario: Showing consecutive elapsed time deltas
- **WHEN** two or more log-captured notes are displayed in the Notes tab without a pinned baseline anchor
- **THEN** each note after the first displays its formatted elapsed time delta from the preceding displayed note (for example, `+14ms`, `+1.42s`, or `-250ms` if captured out of timestamp order)

#### Scenario: Pinning a note as the timing baseline anchor
- **WHEN** the user activates **Set as Timing Baseline** on a note card
- **THEN** that note displays a `Baseline (0ms)` badge and every other log-captured note displays its signed time offset relative to the pinned baseline note's timestamp
- **AND** toggling the baseline off restores consecutive inter-note deltas

#### Scenario: Excluding scratchpad notes from log timing chains when appropriate
- **WHEN** a freeform scratchpad note appears among log-captured notes
- **THEN** the delta calculator clearly distinguishes scratchpad creation time or omits misleading log-latency deltas unless explicitly pinned as the baseline

### Requirement: Capturing surrounding log context when sending to Notes
The live **Logs** tab SHALL provide a **Send with Context (±5 lines)** action in the row context menu (and toolbar menu) that captures the target log row together with up to 5 preceding and 5 following lines from the current displayed log stream.

#### Scenario: Capturing a log entry with surrounding context lines
- **WHEN** the user right-clicks a log row and chooses **Send with Context (±5 lines)**
- **THEN** the system creates a note anchored on that target row that preserves up to 5 preceding and 5 following displayed log lines as collapsible surrounding context inside the note card
- **AND** keeps the Console on the **Logs** tab without interrupting live tailing

#### Scenario: Viewing and copying captured surrounding context
- **WHEN** a note has captured surrounding context lines
- **THEN** the note card displays a toggleable **Context (±N lines)** disclosure section showing the preceding lines, highlighting the primary captured line, and showing the following lines with a copy action

#### Scenario: Handling stream boundaries with fewer than 5 surrounding lines
- **WHEN** the user invokes **Send with Context (±5 lines)** on a row near the start or end of the displayed log stream
- **THEN** the system captures whatever preceding and following lines exist within bounds without error

### Requirement: Jumping from a note back to its live log entry
For any log-captured note whose source entry still exists in the current live **Logs** session buffer, the note card SHALL provide a **Jump to Log** action that returns to the **Logs** tab and selects and scrolls to that entry.

#### Scenario: Jumping to an entry still present in the live log buffer
- **WHEN** the user clicks **Jump to Log** on a note whose `(sourceSessionID, sourceClearEpoch, sourceSequence)` matches an entry in the active live log stream
- **THEN** the Console switches to the **Logs** tab, pauses live auto-tailing if needed so the row stays visible, selects that log entry, and scrolls the viewport to reveal it

#### Scenario: Indicating when a source log entry is no longer in the live buffer
- **WHEN** a note's original log entry has rolled out of the live ring buffer, the log stream was cleared, a different target is selected, or the note was restored from a previous app session
- **THEN** the **Jump to Log** action is disabled or hidden with a tooltip explaining that the source entry is no longer in the active live buffer
