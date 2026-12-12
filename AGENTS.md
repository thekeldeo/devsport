# OpenSpec workflow for DevBar

## Planning and verification

Keep these skills in the main conversation and follow each skill’s planning boundaries.

- `openspec-explore`
- `openspec-propose`
- `openspec-ff-change`
- `openspec-continue-change`
- `openspec-update-change`
- `openspec-verify-change`
- `openspec-sync-specs`
- `openspec-archive-change`
- `openspec-bulk-archive-change`

After propose, fast-forward, or continue, report when the plan is ready and explain that applying it delegates implementation to openspec-executor.

## Applying a change

1. Follow `openspec-apply-change` in the main conversation to check the project, preserve any selected store, and resolve the change. If ambiguous, run `openspec list --json` with the selected store and ask the user. Announce "Using change: <name>".
2. Delegate implementation to the `openspec-executor` agent. Pass the workspace path, change name, selected `--store <id>`, task subset, and user constraints. If custom agents are unavailable, give a worker the instructions in `.codex/agents/openspec-executor.toml`. Implement directly only if the user requests it. The executor itself must work directly and never delegate again.
3. Resolve design conflicts or ambiguity in the main conversation with the user. Use `openspec-update-change` when appropriate, then resume the same executor.
4. Report the change name, schema, progress, completed tasks, and checks. Offer to run `openspec-verify-change` in the main conversation before archiving.
