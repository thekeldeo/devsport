# runtime-filters Specification

## Purpose

Provides persisted filtering controls in the menu bar popover, hiding Docker items by default and supporting optional running-only filtering.

## Requirements

### Requirement: Persist popover filter preferences with Docker hidden by default
The system SHALL persist popover filter preferences (`showDockerItems` and `showRunningOnly`), with `showDockerItems` defaulting to `false` and `showRunningOnly` defaulting to `false` on fresh installs or when upgrading from older preferences.

#### Scenario: Fresh preferences default to hiding Docker items
- **WHEN** DevBar initializes with no prior filter preferences saved
- **THEN** `showDockerItems` is `false` and `showRunningOnly` is `false`

#### Scenario: Filter preferences persist across restarts
- **WHEN** a user toggles `Show Docker` on and restarts DevBar
- **THEN** `showDockerItems` remains `true` on the next launch

### Requirement: Filter out Docker items when Show Docker is disabled
The system SHALL hide all Docker-related runtime items from the menu bar popover when `showDockerItems` is `false`, including Compose stacks, Compose service ports, `.compose` groups, container runtime proxy host ports, and history items tagged as Docker.

#### Scenario: Docker items are hidden by default
- **WHEN** `showDockerItems` is `false` and Docker Compose stacks, Compose service ports, or container runtime proxy ports (such as `com.docker.backend` or `orbstack`) are active
- **THEN** none of those Docker stacks, ports, or Docker history items are displayed in the popover

#### Scenario: Toggling Show Docker reveals Docker items immediately
- **WHEN** the user toggles the `Docker` filter chip ON (`showDockerItems = true`)
- **THEN** active Compose stacks, Compose service ports, and Docker-tagged history items become visible in the popover

### Requirement: Filter to running items only when Running only is enabled
The system SHALL hide stopped history items from the History section when `showRunningOnly` is `true`, while continuing to display Saved Projects with their current process states.

#### Scenario: Running only hides stopped history items
- **WHEN** the user toggles `Running only` ON (`showRunningOnly = true`)
- **THEN** stopped entries in the History section are hidden and only active running items remain in History

### Requirement: Combine filters with text search query
The system SHALL apply `showDockerItems`, `showRunningOnly`, and the text search query conjunctively across popover items.

#### Scenario: Search query respects active Docker filter
- **WHEN** `showDockerItems` is `false` and the user searches for a port or service name owned by a Docker container
- **THEN** the hidden Docker item does not appear until `Show Docker` is enabled
