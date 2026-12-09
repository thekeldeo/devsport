# runtime-category-tabs Specification

## Purpose

Provides a consistent three-tab (`Dev`, `Docker`, `Other`) categorization across both the Menu Bar Popover and the Process Console Window sidebar so developer processes and ports are prioritized by default without mixing Docker or macOS system app ports.

## Requirements

### Requirement: Three-tab navigation in Menu Bar Popover
The Menu Bar Popover SHALL provide a segmented tab selector with three tabs—`Dev` (default), `Docker`, and `Other`—replacing the `Docker` filter chip, and SHALL display only items belonging to the selected tab.

#### Scenario: Popover defaults to Dev tab on launch
- **WHEN** the user opens the Menu Bar Popover for the first time in a session
- **THEN** the `Dev` tab is selected and only `Dev`-category items and Saved Projects are displayed

#### Scenario: Switching tabs updates Popover content immediately
- **WHEN** the user selects the `Docker` or `Other` tab in the Menu Bar Popover
- **THEN** the Popover immediately updates its list to show only items matching that tab

### Requirement: Three-tab navigation in Process Console Window sidebar
The Process Console Window sidebar SHALL replace the `All | User | Ports & Docker` scope selector with the same three tabs (`Dev`, `Docker`, `Other`, defaulting to `Dev`) and SHALL scope the sidebar to listening-port processes, supervised processes, containers, and Saved Projects.

#### Scenario: Console sidebar defaults to Dev tab
- **WHEN** the Process Console Window opens without an explicit target override
- **THEN** the `Dev` tab is selected and the sidebar displays Saved Projects alongside `Dev`-category listening or supervised processes

#### Scenario: Console sidebar excludes non-listening background processes
- **WHEN** a host process has no listening ports and is not supervised by DevBar
- **THEN** it is excluded from the Console sidebar across all three tabs

### Requirement: Port and process category classification
The system SHALL classify each listening port, supervised process, and container into exactly one of `Dev`, `Docker`, or `Other`.

#### Scenario: Developer runtime and workspace ports classify as Dev
- **WHEN** a non-Docker listening port belongs to a watched workspace or a developer runtime (such as `node`, `npm`, `pnpm`, `yarn`, `bun`, `deno`, `vite`, `python`, `go`, `ruby`, `java`, `cargo`, `php`, or local database servers) or is a supervised process
- **THEN** it is classified under the `Dev` tab

#### Scenario: Docker stacks, containers, and proxies classify as Docker
- **WHEN** an item is a Docker Compose stack, a Docker container, or a listening port from a container runtime proxy (such as `com.docker.backend`, `orbstack`, `gvproxy`, `limactl`, `vpnkit-bridge`, or `.composeService`)
- **THEN** it is classified under the `Docker` tab

#### Scenario: Other macOS app and system ports classify as Other
- **WHEN** a non-Docker listening port does not belong to a watched workspace and is not a developer runtime (such as `ControlCenter`, `AirPlayXPCHelper`, `Figma`, `Slack`, or `Spotify`)
- **THEN** it is classified under the `Other` tab

### Requirement: Saved Projects appear only in the Dev tab
Saved Projects SHALL be rendered at the top of the `Dev` tab in both the Menu Bar Popover and the Process Console Window sidebar, and SHALL NOT appear in the `Docker` or `Other` tabs.

#### Scenario: Saved Projects visible in Dev tab and omitted in Docker and Other tabs
- **WHEN** at least one Saved Project exists and the user switches between `Dev`, `Docker`, and `Other`
- **THEN** Saved Projects are shown at the top of `Dev` and are omitted from `Docker` and `Other`

### Requirement: Console navigation aligns tab with target category
Opening the Process Console Window for a specific saved process, host port, or Docker container SHALL switch the Console sidebar tab to the target's category so the target is visible and selected.

#### Scenario: Opening logs for a Docker container selects Docker tab
- **WHEN** the user opens Console logs for a Docker Compose service or container from the Popover
- **THEN** the Console sidebar switches to the `Docker` tab and selects that container

#### Scenario: Opening logs for an Other app port selects Other tab
- **WHEN** the user opens Console logs for a port classified as `Other`
- **THEN** the Console sidebar switches to the `Other` tab and selects that host process

### Requirement: Search filters items within the active tab
Search queries in both the Menu Bar Popover and the Process Console Window SHALL filter only the items belonging to the currently selected tab.

#### Scenario: Search query does not leak items from inactive tabs
- **WHEN** the `Dev` tab is active and the user enters a search query matching a Docker container or an `Other` app port
- **THEN** those non-`Dev` items remain hidden until the user switches to their respective tab
