# demo-sandbox-and-media Specification

## Purpose

Provides a deterministic local demo sandbox and media encoding pipeline so Porthole maintainers can reliably reproduce worktree servers, structured logs, databases, Docker Compose stacks, and saved-project fixtures to generate launch video, GIF, and Retina screenshots for GitHub and `porthole-website`.

## Requirements

### Requirement: Run realistic multi-worktree demo servers with isolated stdout log streams
`./scripts/demo-sandbox.sh start` SHALL initialize a clean Git workspace with `main` and `feat/billing` worktrees, launch `acme-web` (`:5173`), `acme-web-billing` (`:5174`), and `acme-api` (`:8080`) writing stdout and stderr to separate files so Porthole tails live logs immediately, and `./scripts/demo-sandbox.sh stop` SHALL terminate and clean up all sandbox processes.

#### Scenario: Starting and inspecting the Node demo servers in Porthole
- **WHEN** a maintainer runs `./scripts/demo-sandbox.sh start` and opens Porthole
- **THEN** Porthole groups `:5173` (`main`) and `:5174` (`feat/billing`) under separate worktrees, and opening `acme-api :8080` in Porthole Console streams live INFO/DEBUG/WARN/ERROR lines containing valid JSON, SQL, Prisma queries, and multiline stack traces without showing a stdout-unavailable error

#### Scenario: Stopping the demo sandbox
- **WHEN** the maintainer runs `./scripts/demo-sandbox.sh stop`
- **THEN** all demo Node processes (and any sandbox Docker Compose stack) are stopped cleanly and PID tracking is cleared

### Requirement: Stage optional Docker Compose database stack and mprocs fixture for full screenshot coverage
When Docker or OrbStack is available and running, `./scripts/demo-sandbox.sh start` SHALL optionally start a local demo Compose stack (`postgres` and `redis` database services plus a non-database web service) and always generate a ready-to-import `mprocs.yaml` and Notes sample file under `/tmp/porthole-demo`, skipping Docker gracefully with a notice when the daemon is offline.

#### Scenario: Demo sandbox started with Docker daemon running
- **WHEN** a maintainer runs `./scripts/demo-sandbox.sh start` with Docker or OrbStack running
- **THEN** the `DB` tab displays the sandbox `postgres` (`:5432`) and `redis` (`:6379`) containers, the `Docker` tab displays the non-database Compose stack, and `/tmp/porthole-demo/mprocs.yaml` is ready for 1-click import

#### Scenario: Demo sandbox started with Docker daemon offline
- **WHEN** a maintainer runs `./scripts/demo-sandbox.sh start` without a running Docker daemon
- **THEN** the Node worktree servers and `/tmp/porthole-demo/mprocs.yaml` still start without error and the script prints clear instructions for capturing `DB` and `Docker` screenshots

### Requirement: Encode launch video, README GIF, poster, and verify 5 Retina screenshots for README and website
`./scripts/encode-demo.sh` SHALL convert a raw screen recording into `demo-v<version>.mp4`, `demo-v<version>.webm`, `demo-poster-v<version>.jpg`, and a compressed `demo-v<version>.gif`, and a launch media verification helper SHALL check presence and aspect/readability of the GIF and all 5 named Retina PNG screenshots across `docs/media/` and an optional website `public/` target.

#### Scenario: Encoding launch video and GIF for both GitHub README and porthole-website
- **WHEN** a maintainer runs `./scripts/encode-demo.sh <raw-recording> 0.1.0`
- **THEN** the script generates the MP4, WebM, and JPG poster in the website media directory (when present or configured) and writes the README GIF (`docs/media/demo-v0.1.0.gif`) under size bounds suitable for GitHub README rendering

#### Scenario: Verifying required launch media filenames
- **WHEN** the launch media verification script runs against `docs/media/` (and optionally `../porthole-website/public`)
- **THEN** it checks for `demo-v0.1.0.gif` (plus `.mp4`/`.webm`/poster for website) and the five screenshots (`shot-menubar-worktrees.png`, `shot-databases-tab.png`, `shot-console-live-logs.png`, `shot-notes-ai-export.png`, `shot-saved-projects-docker.png`) and exits non-zero with a clear missing-asset list if any required asset is absent
