# compose-stack-control Specification

## Purpose

Monitors local container runtime events and Docker Compose project metadata so containerized ports and stacks are attributed to their owning repositories and toggled directly from the menu bar.

## Requirements

### Requirement: Attribute published container ports to owning repositories via Compose metadata
The system SHALL correlate host ports bound by local container VM proxies (such as Docker Desktop, OrbStack, or Colima) with running container metadata and Compose working-directory labels to attribute those ports to their owning workspace.

#### Scenario: Postgres container port grouped under owning repository
- **WHEN** a Docker Compose service publishes host TCP port `5432` with `com.docker.compose.project.working_dir` matching an indexed repository
- **THEN** the system attributes `:5432` and its service name to that repository instead of listing the container VM proxy binary as an unattached host process

### Requirement: Reflect container and Compose state changes via runtime events
The system SHALL subscribe to container lifecycle events from the local Docker-compatible runtime to update stack status and published ports in real time without continuous `docker ps` polling.

#### Scenario: Container started externally in terminal
- **WHEN** a user runs `docker compose up -d` in a terminal for an indexed repository
- **THEN** the system receives the container start event and updates the repository's Compose stack state and published port rows automatically

#### Scenario: Container runtime unavailable or stopped
- **WHEN** the local Docker-compatible daemon is not installed or is currently stopped
- **THEN** the system marks Compose controls as runtime-offline without error dialogs or rapid retry loops, and resumes automatically when the daemon starts

### Requirement: Execute stack-level Start, Stop, and Restart actions
The system SHALL allow users to start dormant Compose manifests and stop or restart running Compose projects at the stack level.

#### Scenario: Starting a dormant Compose stack
- **WHEN** a user clicks Start on a stopped Compose manifest associated with an indexed workspace
- **THEN** the system invokes `docker compose up -d` in that manifest's directory and transitions the stack state to running once containers start

#### Scenario: Stopping a running Compose stack
- **WHEN** a user clicks Stop on an active Compose stack
- **THEN** the system invokes `docker compose stop` for that project and updates its published ports as inactive once containers stop

#### Scenario: Restarting a running Compose stack
- **WHEN** a user clicks Restart on an active Compose stack
- **THEN** the system invokes `docker compose restart` for that project and reflects the refreshed running state
