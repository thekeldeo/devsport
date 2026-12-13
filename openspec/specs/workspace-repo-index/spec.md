# workspace-repo-index Specification

## Purpose

Discovers and maintains a read-only index of local Git repositories, their active worktrees and checked-out branches, and their Docker Compose manifest files so runtime ports and stacks are attributed to the workspace that owns them.

## Requirements

### Requirement: Index Git repositories and worktrees under configured workspace folders
The system SHALL scan user-configured workspace root directories to discover Git repositories and enumerate all linked worktrees and checked-out branch names for each repository.

#### Scenario: Multi-worktree repository discovered in watched folder
- **WHEN** a configured workspace folder contains a Git repository with a main checkout on `main` and a linked worktree on `feat/billing`
- **THEN** the system indexes both directory paths as distinct worktree entries associated with the parent repository and records their respective branch names

#### Scenario: Detached HEAD worktree indexed
- **WHEN** an indexed worktree is in a detached `HEAD` state
- **THEN** the system records the shortened commit SHA as the worktree branch label instead of failing discovery

### Requirement: Refresh workspace index on filesystem changes without continuous polling
The system SHALL update repository, branch, and manifest entries automatically when directories or Git metadata change under watched workspace folders without executing periodic background `git` polling loops.

#### Scenario: New repository cloned into watched folder
- **WHEN** a user clones or creates a Git repository inside a watched workspace root directory
- **THEN** the system detects the filesystem event and adds the repository and its current branch to the index

#### Scenario: Deleted repository or worktree removed from index
- **WHEN** an indexed repository or worktree directory is removed from disk
- **THEN** the system removes the stale entry from the workspace index

### Requirement: Dynamically attribute live processes running outside watched folders
The system SHALL resolve Git repository and worktree ownership for active runtime processes whose working directory lies outside configured workspace roots when that working directory belongs to a Git worktree.

#### Scenario: Active server running in an unwatched directory
- **WHEN** a listening dev process runs with a working directory inside `~/Downloads/temp-repo` which is not under any configured workspace root
- **THEN** the system resolves `~/Downloads/temp-repo` as a Git repository/worktree and attributes the process to it for as long as the runtime entry remains active

### Requirement: Discover dormant Docker Compose manifests in indexed workspaces
The system SHALL detect standard Compose manifest files (`compose.yaml`, `compose.yml`, `docker-compose.yaml`, `docker-compose.yml`) in indexed repositories and worktrees even when no containers for those manifests are currently running.

#### Scenario: Repository with stopped Compose file indexed
- **WHEN** an indexed worktree root contains a `compose.yaml` file and no containers for that project are running
- **THEN** the system associates the dormant Compose manifest path with that worktree so it is available to start
