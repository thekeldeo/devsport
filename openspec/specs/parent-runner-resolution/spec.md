# parent-runner-resolution Specification

## Purpose

Resolves the actual parent package-manager or script-runner command and project working directory for listening processes spawned through intermediate subshells or detached runtimes so saved projects and relaunches execute the original user command.

## Requirements

### Requirement: Walk past intermediate script subshells to find parent runner
The system SHALL continue walking up the process tree past non-interactive inline-script subshells (`sh -c`, `bash -c`, `zsh -c`, etc.) when the subshell has a non-boundary parent runner, while stopping at interactive shells and shells launched directly by a system, terminal, IDE, or DevBar boundary.

#### Scenario: Package manager spawns child server through an intermediate subshell
- **WHEN** an interactive terminal shell launches `npm run dev`, which spawns `sh -c "next dev"`, which spawns `node .../next dev` listening on a TCP port
- **THEN** the system walks past `sh -c "next dev"` and resolves `npm run dev` and its working directory as the root command

#### Scenario: Interactive login shell remains a hard boundary
- **WHEN** a listening process is spawned directly by an interactive shell such as `-zsh` or `zsh`
- **THEN** the system stops below the interactive shell and does not treat the shell itself as the root command

#### Scenario: Shell launched directly by a boundary stops below the shell
- **WHEN** `DevBarApp` or `launchd` launches `/bin/zsh -lc "npm run dev"`, which spawns `npm run dev` and its child `node` worker
- **THEN** the system stops at `npm run dev` and does not walk up to `/bin/zsh -lc "npm run dev"`

### Requirement: Normalize node-wrapped package manager invocations
The system SHALL normalize resolved ancestor commands that invoke a known Node-based package manager CLI script via a `node` binary into the canonical CLI invocation while preserving all trailing arguments.

#### Scenario: Node-wrapped npm CLI invocation is normalized
- **WHEN** the resolved ancestor command line is `/opt/homebrew/bin/node /opt/homebrew/lib/node_modules/npm/bin/npm-cli.js run dev`
- **THEN** the system normalizes the root command to `npm run dev`

#### Scenario: Node-wrapped yarn or pnpm CLI invocation is normalized
- **WHEN** the resolved ancestor command line invokes `yarn.js`, `yarn.cjs`, `pnpm.cjs`, or `pnpm.mjs` through a `node` executable (e.g., `/usr/local/bin/node /Users/dev/.corepack/yarn.js dev`)
- **THEN** the system normalizes the root command to the canonical package manager CLI command (`yarn dev` or `pnpm ...`)

#### Scenario: Plain Node application command is preserved unchanged
- **WHEN** the resolved root command runs a user script directly with `node` (e.g., `node server.js --port 3000`)
- **THEN** the system preserves `node server.js --port 3000` without rewriting it

### Requirement: Reconstruct parent script from process environment metadata when ancestor is unavailable
The system SHALL inspect package-manager environment metadata from the process arguments/environment block (`npm_lifecycle_event`, `npm_config_user_agent`, `npm_execpath`, `npm_package_json`) and reconstruct the `<manager> run <script>` command and package working directory when process-tree traversal cannot reach a live package-manager ancestor.

#### Scenario: Detached or reparented child process retains package manager environment
- **WHEN** a listening `node` process is reparented to `launchd` (or its parent `npm`/`pnpm`/`yarn`/`bun` replaced itself via `exec`) and its environment contains `npm_lifecycle_event=dev`, `npm_config_user_agent=pnpm/9.12.0 ...`, and `npm_package_json=/Users/dev/app/package.json`
- **THEN** the system reconstructs `pnpm run dev` as the root command and `/Users/dev/app` as the working directory

#### Scenario: Live parent runner and workspace override take precedence over environment reconstruction
- **WHEN** a listening process has both a live ancestor command (e.g., `pnpm --filter web dev`) and package-manager environment variables, or has a user-configured workspace restart command override
- **THEN** the workspace restart command override takes highest precedence, followed by the live ancestor command, with environment reconstruction used only as a fallback

### Requirement: Preserve save-and-relaunch fidelity
The system SHALL store the resolved parent runner command and project working directory when recording port history or saving a discovered port into a saved project so subsequent relaunches execute the parent script.

#### Scenario: Saving or relaunching a port discovered under npm run dev
- **WHEN** a user saves or restarts a listening port whose child `node` process was started by `npm run dev`
- **THEN** the saved project entry and port history record `npm run dev` and the project directory rather than the internal child `node` command
