# folder-runtime-grouping Specification

## Purpose

Organizes active developer ports and Docker Compose stacks into per-folder runtime cards across both Git worktrees and plain project directories, separates root/daemon listeners into a background services section, and provides one-click actions on every folder card to open that folder in Finder or in the user's preferred code editor.

## Requirements

### Requirement: Group active ports and Compose stacks by owning project folder
The system SHALL group non-noise developer ports and Docker Compose stacks into folder cards keyed by their owning Git worktree root directory when inside a Git repository, or by their working directory when running inside a non-Git user/project folder.

#### Scenario: Git worktree server and Compose stack grouped under worktree root folder
- **WHEN** a repository checked out at `~/code/my-saas` on branch `feat/billing` runs a dev process in `~/code/my-saas/apps/web` on `:3000` and a Compose database on `:5432`
- **THEN** the system groups both `:3000` and `:5432` (along with the stack's Compose lifecycle controls) under a single `my-saas` folder card rooted at `~/code/my-saas` displaying branch `feat/billing`

#### Scenario: Non-Git Docker Compose stack and process grouped under working folder
- **WHEN** a Docker Compose project or developer server runs with working directory `~/docker/local-infra` which is not a Git repository
- **THEN** the system renders a `local-infra` folder card rooted at `~/docker/local-infra` containing its published ports and Compose stack `Start` / `Restart` / `Stop` controls

#### Scenario: Disambiguating folder cards with abbreviated path display
- **WHEN** the menu bar popover renders a folder card for `/Users/dev/work/api`
- **THEN** the card header displays the folder name `api` alongside its home-abbreviated path `~/work/api`

### Requirement: Separate root and system-daemon dev listeners into Background Services
The system SHALL place developer-tier listeners that have no working directory or run from root or system-daemon directories (`/`, `/var`, `/private/var`, `/opt/homebrew/var`, `/usr/local/var`, `/System`, `/Library`, `/usr`, `/bin`, `/sbin`) into a separate Background Services section without folder-level open actions.

#### Scenario: Global Homebrew Redis daemon placed under Background Services
- **WHEN** `redis-server` listens on `:6379` with working directory `/opt/homebrew/var/db/redis` or `/`
- **THEN** the system lists `:6379` under Background Services rather than creating a folder card for `/` or `/opt/homebrew/var/db/redis`

### Requirement: Open any folder group in Finder or preferred code editor
The system SHALL provide both an Open in Finder button and an Open in Code Editor button on every folder card header in the menu bar popover.

#### Scenario: Clicking Open in Finder on a folder card
- **WHEN** a user clicks the Open in Finder button on a folder card for `~/code/my-saas`
- **THEN** the system opens macOS Finder rooted at `~/code/my-saas`

#### Scenario: Clicking Open in Code Editor on a folder card
- **WHEN** a user clicks the Open in Code Editor button on a folder card for `~/docker/local-infra`
- **THEN** the system launches or focuses the user's preferred code editor rooted at `~/docker/local-infra`
