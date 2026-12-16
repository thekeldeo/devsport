# runtime-category-tabs Specification

## Purpose

Provides a consistent three-tab (`Dev`, `Docker`, `Other`) categorization across both the Menu Bar Popover and the Process Console Window sidebar so developer processes and ports are prioritized by default without mixing Docker or macOS system app ports.

## Requirements

### Requirement: Five-tab navigation in Menu Bar Popover
The Menu Bar Popover SHALL provide a segmented tab selector with five tabs—`Dev` (default), `DB` (Databases), `AI` (AI Agents), `Docker`, and `Other`—and SHALL display only items belonging to the selected tab.

#### Scenario: Popover defaults to Dev tab on launch
- **WHEN** the user opens the Menu Bar Popover for the first time in a session
- **THEN** the `Dev` tab is selected and only `Dev`-category items and Saved Projects are displayed

#### Scenario: Switching tabs updates Popover content immediately
- **WHEN** the user selects the `DB`, `AI`, `Docker`, or `Other` tab in the Menu Bar Popover
- **THEN** the Popover immediately updates its list to show only items matching that tab

### Requirement: Five-tab navigation in Process Console Window sidebar
The Process Console Window sidebar SHALL provide the same five tabs (`Dev`, `DB`, `AI`, `Docker`, and `Other`, defaulting to `Dev`) and SHALL scope the sidebar to listening-port processes, supervised processes, containers, and Saved Projects.

#### Scenario: Console sidebar defaults to Dev tab
- **WHEN** the Process Console Window opens without an explicit target override
- **THEN** the `Dev` tab is selected and the sidebar displays Saved Projects alongside `Dev`-category listening or supervised processes

#### Scenario: Console sidebar excludes non-listening background processes
- **WHEN** a host process has no listening ports and is not supervised by DevBar
- **THEN** it is excluded from the Console sidebar across all five tabs

### Requirement: Port and process category classification
The system SHALL classify each unowned listening port, supervised process, and container into exactly one of `Dev`, `DB`, `AI`, `Docker`, or `Other`.

#### Scenario: Developer runtime and workspace ports classify as Dev
- **WHEN** a non-database, non-AI-agent, non-Docker listening port belongs to a watched workspace, a developer runtime (such as `node`, `npm`, `pnpm`, `yarn`, `bun`, `deno`, `vite`, `python`, `go`, `ruby`, `java`, `cargo`, `php`), a workspace `.sh` script, or a Saved Project, or is a non-database, non-AI-agent supervised process
- **THEN** it is classified under the `Dev` tab

#### Scenario: Host AI agent and local AI runtime ports classify as AI
- **WHEN** an unowned host listening port or process belongs to an AI coding agent, an AI desktop helper wrapper (such as `/Applications/Claude.app/Contents/Helpers/disclaimer` invoking `claude`), an MCP server, or a local AI/LLM runtime (such as `claude`, `codex`, `gemini`, `opencode`, `aider`, `goose`, `cursor-agent`, `copilot-language-server`, `ollama`, `llama-server`, `lmstudio`, or `litellm`)
- **THEN** it is classified under the `AI` tab rather than `Dev` or `Other`, even when its working directory matches a watched workspace

#### Scenario: Docker AI agent and local LLM containers classify as AI
- **WHEN** a non-database Docker Compose service or standalone Docker container matches an AI agent or local LLM service name, container image name, or well-known local AI port (such as `ollama` on `:11434`, `open-webui`, `vllm`, `litellm`, `localai`, or `openhands`)
- **THEN** the container and its published ports classify under the `AI` tab rather than `Docker`

#### Scenario: Host database servers classify as DB
- **WHEN** an unowned host listening port or process runs a database or datastore server (such as `postgres`, `postmaster`, `mysqld`, `mariadbd`, `redis-server`, `valkey-server`, `mongod`, `clickhouse`, or `minio`)
- **THEN** it is classified under the `DB` tab rather than `Dev`, `AI`, or `Other`

#### Scenario: Docker database containers classify as DB
- **WHEN** a Docker Compose service or standalone Docker container matches a database service name, container image name, or well-known database port
- **THEN** the container and its published database ports classify under the `DB` tab rather than `Docker` or `AI`

#### Scenario: Docker stacks, containers, and proxies classify as Docker
- **WHEN** an item is a Docker Compose stack, a non-database and non-AI Docker container, or a listening port from a container runtime proxy (such as `com.docker.backend`, `orbstack`, `gvproxy`, `limactl`, `vpnkit-bridge`, or non-database, non-AI `.composeService`)
- **THEN** it is classified under the `Docker` tab

#### Scenario: Other macOS app and system ports classify as Other
- **WHEN** a non-Docker listening port does not belong to a watched workspace or workspace `.sh` script and is not a developer runtime, AI agent, or database server (such as `ControlCenter`, `AirPlayXPCHelper`, `Figma`, `Slack`, or `Spotify`)
- **THEN** it is classified under the `Other` tab

### Requirement: Saved Projects appear only in the Dev tab
Saved Projects SHALL be rendered at the top of the `Dev` tab in both the Menu Bar Popover and the Process Console Window sidebar, and SHALL NOT appear in the `DB`, `AI`, `Docker`, or `Other` tabs.

#### Scenario: Saved Projects visible in Dev tab and omitted in Docker and Other tabs
- **WHEN** at least one Saved Project exists and the user switches between `Dev`, `Docker`, and `Other`
- **THEN** Saved Projects are shown at the top of `Dev` and are omitted from `Docker` and `Other`

#### Scenario: Saved Projects omitted in DB tab
- **WHEN** at least one Saved Project exists and the user switches to the `DB` tab
- **THEN** Saved Projects are omitted from `DB`

#### Scenario: Saved Projects omitted in AI tab
- **WHEN** at least one Saved Project exists and the user switches to the `AI` tab
- **THEN** Saved Projects are omitted from `AI`

### Requirement: Console navigation aligns tab with target category
Opening the Process Console Window for a specific saved process, host port, AI agent item, database item, or Docker container SHALL switch the Console sidebar tab to the target's category so the target is visible and selected.

#### Scenario: Opening logs for a host or Docker AI agent routes to AI tab
- **WHEN** the user opens Console logs for a host AI agent port/process or a Docker AI container from the Popover
- **THEN** the Console sidebar switches to the `AI` tab and selects that AI agent process or container

#### Scenario: Opening logs for a host or Docker database routes to DB tab
- **WHEN** the user opens Console logs for a host database port/process or a Docker database container from the Popover
- **THEN** the Console sidebar switches to the `DB` tab and selects that database process or container

#### Scenario: Opening logs for a Docker container selects Docker tab
- **WHEN** the user opens Console logs for a non-database, non-AI Docker Compose service or container from the Popover
- **THEN** the Console sidebar switches to the `Docker` tab and selects that container

#### Scenario: Opening logs for an Other app port selects Other tab
- **WHEN** the user opens Console logs for a port classified as `Other`
- **THEN** the Console sidebar switches to the `Other` tab and selects that host process

### Requirement: Search filters items within the active tab
Search queries in both the Menu Bar Popover and the Process Console Window SHALL filter only the items belonging to the currently selected tab.

#### Scenario: Search query does not leak items from inactive tabs
- **WHEN** the `Dev` tab is active and the user enters a search query matching a Docker container or an `Other` app port
- **THEN** those non-`Dev` items remain hidden until the user switches to their respective tab

### Requirement: Unified Databases tab includes host and Docker database items
The `DB` (Databases) tab in both the Menu Bar Popover and the Process Console Window sidebar SHALL aggregate all unowned active host database servers and Docker database containers (including Compose database services and standalone database containers), detected by process/service name, container image name, or well-known database port.

#### Scenario: Popover DB tab lists both host database ports and Docker database container ports
- **WHEN** a host `redis-server` listens on `:6379` and a Docker Compose `postgres:16-alpine` container publishes `:5432` while `vite` runs on `:5173` and `nginx` runs in Docker on `:8080`
- **THEN** selecting `DB` in the Menu Bar Popover displays `:6379` (`redis-server`) and `:5432` (`postgres`), while `:5173` stays in `Dev` and the `nginx` container/stack stays in `Docker`

#### Scenario: Console DB tab lists both host database processes and Docker database containers
- **WHEN** the user switches to `DB` in the Process Console Window sidebar while both a host `minio` process and Docker `postgres` and `redis` containers are running
- **THEN** the sidebar lists both the host `minio` process and the Docker `postgres` and `redis` containers, grouped consistently with workspace/other grouping rules

#### Scenario: Docker database container detected by image name or well-known port
- **WHEN** a running Docker container has a generic service name such as `storage` or `primary` but uses image `minio/minio` or publishes well-known database port `5432`
- **THEN** the container and its published port classify under the `DB` tab in both the Popover and Console sidebar

### Requirement: Unified AI Agents tab includes host and Docker AI agent items
The `AI` tab in both the Menu Bar Popover and the Process Console Window sidebar SHALL aggregate all unowned active host AI agent processes (including macOS AI app helpers and MCP servers) and running Docker AI agent or local LLM containers, without misclassifying regular workspace servers whose directory path happens to contain AI-related words.

#### Scenario: Popover AI tab lists Claude helper, CLI agents, and local AI servers
- **WHEN** `/Applications/Claude.app/Contents/Helpers/disclaimer --pgroup -- ".../claude"` listens on `:62680` inside a watched workspace, `ollama` listens on `:11434`, and `npm run dev` listens on `:3000` in the same workspace
- **THEN** selecting `AI` in the Menu Bar Popover displays `:62680` and `:11434` under an AI Agents section header, while `:3000` stays in `Dev`

#### Scenario: Console AI tab lists host AI agents and Docker AI containers
- **WHEN** the user switches to `AI` in the Process Console Window sidebar while both a host `codex` process and a running Docker `ollama/ollama` container are active
- **THEN** the sidebar lists both the host `codex` process and the Docker `ollama` container

#### Scenario: Workspace dev server in an AI-named directory stays in Dev
- **WHEN** a standard `node` or `vite` server runs with working directory `/Users/dev/claude-clone` or `/Users/dev/codex-api` without invoking an AI agent binary or package
- **THEN** it remains classified in the `Dev` tab rather than `AI`
