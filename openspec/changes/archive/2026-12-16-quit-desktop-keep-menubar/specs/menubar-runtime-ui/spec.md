# Spec Delta

## ADDED Requirements

### Requirement: Menu bar status item supports right-click context menu for whole-app quit
The system SHALL preserve left-click toggling of the menu bar runtime popover and SHALL present a native context menu on right-click (or Control-click) of the menu bar status item containing actions to open the Process Log Console window and to quit the entire application. Invoking Quit from the right-click context menu or the popover footer SHALL perform a whole-application quit rather than a desktop-only quit.

#### Scenario: Left-clicking the menu bar status item toggles the popover
- **WHEN** the user left-clicks the menu bar status item
- **THEN** the system toggles the runtime popover open or closed without showing the right-click context menu

#### Scenario: Right-clicking the menu bar status item opens the context menu and quits the whole app
- **WHEN** the user right-clicks (or Control-clicks) the menu bar status item and chooses Quit
- **THEN** the system dismisses any open popover and initiates a full application termination, exiting both the desktop app and the menu bar status item (after confirming if supervised processes are running)

#### Scenario: Clicking Quit in the menu bar popover footer quits the whole app
- **WHEN** the user opens the menu bar popover and clicks Quit in the footer
- **THEN** the system initiates a full application termination, exiting both the desktop app and the menu bar status item
