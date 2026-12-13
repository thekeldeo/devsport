# Spec Delta

## Purpose

Allows developers to select any two saved notes in the Console Notes tab and compare their payloads using semantic JSON diffing or line-level SQL and plain-text diffing.

## ADDED Requirements

### Requirement: Selecting two notes to compare
The Console **Notes** tab SHALL allow the user to select up to two notes for comparison, swap left and right sides, and exit comparison mode without modifying or deleting either note.

#### Scenario: Marking two notes for comparison opens the diff inspector
- **WHEN** the user toggles **Compare** on a first note and then toggles **Compare** on a second note
- **THEN** the Notes tab displays the two-note comparison inspector showing the left and right note headers (timestamp, service label, and annotation summary) alongside their diff
- **AND** provides controls to swap the left and right notes or exit comparison mode

#### Scenario: Comparing while only one note is selected
- **WHEN** the user toggles **Compare** on a single note
- **THEN** the Notes tab displays a compact comparison banner prompting the user to pick a second note or cancel comparison

#### Scenario: Deleting a compared note exits or updates comparison cleanly
- **WHEN** a note currently participating in a comparison is deleted or Notes are cleared
- **THEN** the system removes that note from the comparison state and exits the diff inspector cleanly without crashing or retaining stale references

### Requirement: Semantic JSON diff between two JSON notes
When both compared notes contain valid JSON payloads, the comparison inspector SHALL compute a semantic structural diff that ignores object key ordering and highlights added, removed, and changed JSON paths and values.

#### Scenario: Ignoring object key reordering in semantic JSON diff
- **WHEN** two compared notes contain JSON objects with identical keys and values serialized in different key orders
- **THEN** the semantic JSON diff reports zero differences rather than showing spurious line changes

#### Scenario: Highlighting added, removed, and modified JSON fields
- **WHEN** two compared JSON notes differ in nested object fields or array elements
- **THEN** the diff inspector lists each changed JSONPath (for example, `$.user.role` or `$.items[1].price`) with clear visual indicators for added, removed, and changed values (showing both before and after values)
- **AND** allows toggling between **Changes Only** and **Full Context** as well as copying the diff summary to the clipboard

#### Scenario: Respecting nested JSON expansion during comparison
- **WHEN** compared JSON notes contain stringified nested JSON fields and nested JSON expansion is enabled
- **THEN** the semantic diff compares the expanded nested JSON structures rather than treating them as opaque single-line strings

### Requirement: Line-level diff for SQL and plain-text notes
When at least one compared note is not JSON (such as SQL queries, stack traces, or plain-text notes), the comparison inspector SHALL render a line-level diff over each note's formatted payload or message.

#### Scenario: Comparing two formatted SQL notes
- **WHEN** the user compares two SQL notes (or two notes with primary SQL payloads)
- **THEN** the comparison inspector diffs their formatted multi-line SQL clause output, visually highlighting added, removed, and unchanged lines

#### Scenario: Comparing heterogeneous or plain-text notes
- **WHEN** the user compares a plain-text note against another plain-text, SQL, or JSON note
- **THEN** the comparison inspector falls back to a deterministic line-level diff of their formatted text representations and supports copying the unified diff output
