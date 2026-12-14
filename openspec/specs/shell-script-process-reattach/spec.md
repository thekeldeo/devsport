# shell-script-process-reattach Specification

## Purpose

Preserves script-file shell root commands in process-tree resolution, re-attaches running shell-script Saved Project processes across application relaunches, and ensures Saved Project and workspace shell-script processes classify under Dev.

## Requirements

### Requirement: Preserve script-file shell root commands
When a listening or supervised child process is launched through a script-file shell invocation (`sh`, `bash`, or `zsh` executing a `.sh` script file), the system SHALL resolve the script-file shell as the root command, root PID, and working directory instead of stopping at the child binary, while still stopping before interactive shells and terminal, IDE, or launcher boundaries.

#### Scenario: Script-file shell directly spawns a listening binary
- **WHEN** an interactive terminal shell (`-zsh`) or `launchd` runs `/bin/sh ./local-minio/start-minio.sh` in `/Users/dev/app`, which spawns `minio` listening on `:9000`
- **THEN** the system resolves `/bin/sh ./local-minio/start-minio.sh` as the root command, the script shell's PID as the root PID, and `/Users/dev/app` as the working directory, stopping below `-zsh` or `launchd`

#### Scenario: Script-file shell with arguments spawns child through an inline subshell
- **WHEN** `DevBarApp` or `launchd` runs `/bin/zsh -lic "./run-local.sh rest-api"`, which spawns `/bin/bash ./run-local.sh rest-api`, which spawns `sh -c "..."`, which spawns `rest-api`
- **THEN** the system walks past the intermediate `sh -c` subshell, resolves `/bin/bash ./run-local.sh rest-api` as the root command and its PID as the root PID, and stops below the `/bin/zsh -lic` boundary shell

#### Scenario: Display name reflects the shell script and subcommand
- **WHEN** the resolved root command is `/bin/sh ./local-minio/start-minio.sh` or `/bin/bash ./run-local.sh rest-api`
- **THEN** the derived process display name reflects the script name and subcommand (`start-minio.sh` or `run-local.sh rest-api`) rather than the generic interpreter name (`sh` or `bash`)

### Requirement: Match equivalent shell-script commands and subfolder working directories
The system SHALL treat direct script invocations (`./script.sh args`), interpreter-prefixed invocations (`sh`/`bash`/`zsh [flags] script.sh args`), and resolved script paths as equivalent when matching running processes to Saved Project definitions, including when the script changes into a subdirectory within the configured working directory.

#### Scenario: Direct saved script command matches interpreter-prefixed live process
- **WHEN** a Saved Project process defines command `./run-local.sh rest-api` in `/Users/dev/app` and a live process runs `/bin/bash ./run-local.sh rest-api` (or `bash -euo pipefail ./run-local.sh rest-api`)
- **THEN** the commands are treated as equivalent, while `/bin/bash ./run-local.sh worker` is not treated as equivalent

#### Scenario: Script changes into a subdirectory inside the saved working directory
- **WHEN** a Saved Project process defines command `./local-minio/start-minio.sh` in `/Users/dev/app` and the live script shell or child has changed its working directory to `/Users/dev/app/local-minio`
- **THEN** the system matches the running process to that Saved Project entry, while an unrelated `./start-minio.sh` running in `/Users/dev/other` does not match

### Requirement: Re-attach running Saved Project processes across DevBar relaunches
On application relaunch, the system SHALL re-attach previously running or externally started Saved Project processes—including `./*.sh` processes—as Running by matching resolved root commands, live ancestor chains, and persisted PID/PGID attachment hints validated against PID reuse, without duplicating them in unowned lists.

#### Scenario: Running shell-script saved process re-attaches after quitting and reopening DevBar
- **WHEN** a Saved Project launches `./run-local.sh rest-api`, the user quits and reopens DevBar (clearing in-memory supervisor state), and the process is still running
- **THEN** the Saved Project row displays as Running with live port, PID/metrics, and Stop, Restart, and Logs controls, and its ports and PIDs are omitted from unowned Active Ports and Console Workspaces/Other groups

#### Scenario: Script using exec re-attaches via validated persisted PID and PGID hint
- **WHEN** a Saved Project script `./local-minio/start-minio.sh` replaces itself via `exec minio` so the shell command line is no longer present, and DevBar quits and reopens while `minio` remains running in the persisted PID/PGID
- **THEN** the system validates the persisted hint against process ownership/workspace/start-time checks and re-attaches the running `minio` process to the Saved Project entry, whereas an unrelated reused PID fails validation and is ignored

#### Scenario: Stopping or restarting a re-attached process terminates the full process tree
- **WHEN** the user triggers Stop or Restart on a re-attached `./*.sh` Saved Project process after relaunch
- **THEN** the system terminates both the script shell root process and all descendant worker processes and releases its listening ports

### Requirement: Classify Saved Project and workspace shell-script processes under Dev
The system SHALL classify host processes and listening ports launched via a non-database workspace `.sh` script or matched to a Saved Project under the `Dev` tab rather than `Other`, even when the folder is not a Git repository or the child binary is not a built-in runtime name.

#### Scenario: Custom binary launched via workspace .sh script classifies as Dev
- **WHEN** `./run-local.sh rest-api` runs inside a non-Git project directory `/Users/dev/my-app` and spawns a custom `rest-api` binary listening on `:8080`
- **THEN** the process and port classify under `Dev` instead of `Other`

#### Scenario: Process matched to a Saved Project routes to Dev instead of Other
- **WHEN** a running process with a non-built-in binary name is matched to a Saved Project process definition
- **THEN** it remains visible under Saved Projects in the `Dev` tab and opening Console logs for it selects the `Dev` tab rather than `Other`
