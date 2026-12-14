# Design

## Context

ProcessConsoleWindowView hides logDetail with opacity. RuntimeStore.updateScratchpadNote launches detached analysis on message changes despite the 300 ms save debounce. Profiling must establish which work contributes to lag.

## Goals / Non-Goals

Keep edits local to the active native text buffer. Preserve the mounted log viewport contract. Exclude language servers, query execution, automatic formatting and changes to Logs inspection or export.

## Decisions

1. Give Notes a dedicated SwiftUI host and document controller independent of RuntimeStore observation. Pass only immutable strings through Send to Notes. Keep the log viewport mounted to preserve pause state, gate its updates and layout while hidden, then reconcile once from the retained buffer on return. Opacity alone leaves subscriptions active.
2. Wrap AppKit NSTextView in a scroll view with line numbers and accessible fold controls. Native text storage owns edits and undo per document. A SwiftUI binding of the entire string risks selection resets. Disable smart substitutions and route keyboard commands to the focused editor. Keep secondary actions such as export in an overflow menu.
3. Track dirty UTF-16 ranges and revision per document. Coalesce edits, cancel older work and scan off the main actor from a stable line boundary until lexical state converges. Respect quotes, escapes and comments when matching delimiters. Recognize SQL clauses, query method chains and contiguous exception frames with bounded local rules. Prioritize visible lines and yield between chunks. Apply temporary attributes only for matching document and revision. Full-document parsing per key would repeat the current workload.
4. Use TextKit layout to hide folded ranges with a visible disclosure marker. Replacing source with placeholders complicates clipboard and undo. Expand on find or edits touching hidden boundaries and invalidate intersecting ranges. Keep selection and marked text intact during styling.

## Risks / Trade-offs

- Ambiguous snippets or giant lines → cap scanning per pass and fall back to plain text.
- Hidden renderer still receiving updates → count layouts and editor invalidations under continuous traffic.
- Stale saves → serialize writes, flush the latest revision on quit and retain dirty state for retry on failure.

## Migration Plan

Reuse the version 1 LogNotesStore envelope through an adapter. Map each entry by ID to one document, edit the message field and retain all other fields including annotations and context accessible through document details. Keep existing persistence debounce. Verify round trips with a copy of legacy data before rollout. Rollback uses the previous app with the same envelope. Reconcile conflicting pending Notes deltas before archive to prevent reintroducing retired requirements.
