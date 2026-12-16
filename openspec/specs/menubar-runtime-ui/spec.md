# menubar-runtime-ui Specification

## Purpose

Presents active developer ports, supervised process logs, Docker Compose stacks, workspace quick-open handoffs, and user preferences inside a lightweight macOS menu bar popover and native Settings window.

## Requirements

### Requirement: Display menu bar item with grouped workspace runtime popover
The system SHALL live in the macOS menu bar without occupying a persistent Dock icon and open a popover grouping Tier 1 host ports and Compose stacks under their owning repository and branch, followed by Tier 2 unattached dev ports and a collapsed Tier 3 system-port section.

#### Scenario: Viewing active workspace with both host server and Compose service
- **WHEN** a user opens the menu bar popover while a repository on branch `feat/billing` runs a host server on `:3000` and a Compose database on `:5432`
- **THEN** the popover renders a single group header for that repository and branch containing both `:3000` (with CPU/RAM and process controls) and `:5432` (with Compose controls)

#### Scenario: Toggling collapsed system ports
- **WHEN** a user expands the collapsed system/app ports section in the popover
- **THEN** the popover reveals Tier 3 ports (such as macOS `ControlCenter` or desktop app listeners) and collapses them again when toggled closed

### Requirement: Provide inline log viewer and Terminal handoff for supervised processes
The system SHALL allow users to inspect the latest buffered output of any supervised host process inside the popover and offer a secondary action to relaunch or open a shell in the user's configured Terminal application.

#### Scenario: Inspecting logs after a supervised restart
- **WHEN** a user restarts a host port in-app and clicks the Logs action on that row
- **THEN** the popover displays the buffered output lines for that supervised process with live updates as new lines arrive

#### Scenario: Opening workspace in preferred IDE or Terminal
- **WHEN** a user clicks the IDE or Terminal button on a workspace header (or chooses Open in Terminal on a port row)
- **THEN** the system launches or focuses the configured IDE or Terminal application rooted at that workspace's directory path

### Requirement: Persist workspace roots, tool preferences, and login-item setting
The system SHALL provide a native Settings window allowing users to add or remove watched workspace root folders, choose their default IDE and Terminal from installed applications, configure optional per-workspace restart commands, and toggle launch at login.

#### Scenario: Adding a watched workspace root folder
- **WHEN** a user adds `~/Projects` in Settings
- **THEN** the system persists the folder path across app restarts and immediately triggers initial repository and Compose discovery for `~/Projects`

#### Scenario: Enabling launch at login
- **WHEN** a user enables the Launch at Login toggle in Settings
- **THEN** the system registers the application as a macOS login item and unregisters it when toggled off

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
