# Design

## Context

DevBarApp applies M3Color.primary to three scenes. MaterialTheme and MaterialComponents supply typography, spacing, custom controls and layout helpers across five views. The package targets macOS 14. The runtime category, history flag and console responsiveness specs constrain navigation and live updates.

## Goals / Non-Goals

**Goals**

Use platform defaults for interaction and hierarchy. Keep project identity, process state and log content easy to scan in narrow views.

**Non-Goals**

No new navigation destinations, runtime filters, theme switcher, storage changes or minimum OS increase. Earlier sketches illustrate visual direction only.

## Decisions

1. Remove scene tint overrides and use semantic foreground styles, system fonts and SF Symbols. Retinting M3 components would retain custom focus and selection behavior. Let macOS render toolbar and sidebar materials automatically so newer effects require no custom glass or version checks.
2. Keep NavigationSplitView and MenuBarExtra. Bind segmented Pickers and standard search fields to existing category and query state. Use sidebar List selection with stable target IDs, separate disclosure controls and compact section rows in the popover. Keep primary actions visible and put overflow actions in labeled menus. A single shared list would impose window selection semantics on the popover.
3. Use native toolbar buttons, toggles and menus for actions and filters. Keep the existing log rendering and buffering path, using the system text background and monospaced font. Rebuilding output as a table risks changing selection, wrapping and scroll anchoring. Pair semantic severity colors with labels or symbols.
4. Use a native TabView for Settings and grouped Forms for preferences and project fields. Reuse validation, bindings and save/cancel actions. Preserve any needed wrapping layout independent of the theme. Limit shared custom views to domain information such as labeled runtime status.

## Risks / Trade-offs

- Native row selection can compete with disclosure or action clicks → test folder selection, collapse and row actions independently during refresh.
- Native controls may exceed popover width → prioritize names and action access, truncate secondary paths with full help text and check the smallest supported window.
- Selection backgrounds can obscure colored indicators → verify selected and inactive rows in both appearances and with Increase Contrast.

## Migration Plan

Migrate one surface at a time while old helpers still compile. Remove unused theme files after the final consumer moves. Reverting the presentation changes restores the prior UI without migrating data.
