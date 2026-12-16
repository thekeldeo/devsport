# Proposal

## Why

Quitting Devsport today (`Cmd+Q`, app menu Quit, or Dock Quit) terminates the entire process, killing both the menu bar monitor and any supervised processes. Users want standard quit actions to dismiss only the desktop app (console/settings windows and Dock presence) while keeping the menu bar companion alive in the background, reserving a full exit for explicit whole-app quit actions.

## What Changes

- **Desktop-only quit on standard Quit (`Cmd+Q`, app menu Quit, Dock Quit)**: Standard quit closes desktop windows (Console and Settings) and transitions Devsport to menu-bar-only mode (`.accessory` activation policy, hidden from Dock and `Cmd+Tab`) without terminating the process or stopping supervised processes.
- **Restore desktop mode on reopen**: Opening the Console or Settings from the menu bar, or relaunching Devsport from Finder/Spotlight, restores `.regular` activation policy (Dock icon and `Cmd+Tab` presence) and presents the desktop window.
- **Right-click context menu on the menu bar status item**: Left-clicking the menu bar icon continues to toggle the runtime popover; right-clicking opens a native context menu with quick actions including **Open Console** and **Quit Devsport** (full quit).
- **Whole-app quit via `Cmd+Shift+Q`, menu bar right-click Quit, or popover Quit**: Explicit whole-app quit triggers full process termination, preserving the existing confirmation alert when supervised processes are running. System logout/restart/shutdown events also perform a full termination so macOS is never blocked.

## Capabilities

### New Capabilities

<!-- None: this change modifies existing desktop window lifecycle and menu bar UI capabilities. -->

### Modified Capabilities

- `macos-log-console-window`: Change standard quit (`Cmd+Q`, app menu Quit, Dock Quit) to dismiss only the desktop app (closing windows and hiding Dock/`Cmd+Tab` presence) while keeping the menu bar running, restore desktop mode on reopen, and bind whole-app quit to `Cmd+Shift+Q` (plus explicit menu bar quit actions and OS shutdown).
- `menubar-runtime-ui`: Add right-click context menu support on the menu bar status item (including full **Quit Devsport** and **Open Console**) while keeping left-click popover toggling and ensuring the popover footer Quit button performs a full quit.

## Impact

- `Sources/DevBarApp/DevBarApp.swift`: Replace or wrap `MenuBarExtra` with a native `NSStatusItem` + `NSPopover` controller for left-click popover / right-click context menu support, update `AppDelegate` quit/reopen/activation-policy lifecycle, and add `Cmd+Q` (desktop-only quit) and `Cmd+Shift+Q` (full quit) command/key handling.
- `Sources/DevBarApp/Views/MenuBarPopoverView.swift`: Wire popover footer Quit and Console/Settings open actions through the unified app lifecycle controller.
- `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift`: Ensure opening/focusing the console window restores `.regular` activation policy consistently.
- `Tests/DevBarCoreTests/`: Add unit tests covering quit-mode decision logic (desktop-only quit vs explicit full quit vs system shutdown/logout).
