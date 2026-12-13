## Context
Supervised output uses a shared pipe and the service publishes immediately at 200 pending entries.
## Goals / Non-Goals
Keep capture and display work bounded. Preserve other runtime sources and avoid attaching to external terminals.
## Decisions
Separate streams at launch since text cannot identify stderr. Gate Node/npm sources before subscription and replay. Use bounded batching and paced snapshots to avoid repeated full UI work per burst.
## Risks / Trade-offs
Hidden stderr → document missing diagnostics. Inherited stdout includes build children. External terminals → offer supervised capture where available.
