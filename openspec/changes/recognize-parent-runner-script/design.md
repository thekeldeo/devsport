# Design

## Context

See `proposal.md` for motivation and `specs/parent-runner-resolution/spec.md` for required behavior.

Currently:
- `ProcessTreeResolver.resolveRoot` (`Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift`) walks `ppid` up to 16 hops and stops as soon as `isBoundaryProcess` returns `true`. Because `boundaryNames` includes all shells (`sh`, `bash`, `zsh`, `fish`, `nu`, `pwsh`), any package manager that spawns a script via `sh -c "<script>"` causes traversal to stop at the child `node` process instead of the parent runner (`npm`, `yarn`, `pnpm`, `bun`, `make`, etc.).
- `CProcSupport.c` (`devbar_pid_cmdline`) already queries `KERN_PROCARGS2` via `sysctl`, which returns `argc`, `exec_path`, `argv[0..argc-1]`, and the process's `envp` strings right after `argv`. Currently `devbar_pid_cmdline` stops after `argc` arguments and discards `envp`.
- `PortProbe.readProcessInfo(pid:)` populates `RawProcessInfo` without any runner environment metadata.

## Goals / Non-Goals

**Goals:**
- Resolve the actual parent runner command across intermediate `-c` subshells (`sh -c`, `bash -c`, `zsh -c`, etc.).
- Normalize node-wrapped package-manager CLI paths (`node .../npm-cli.js run dev` → `npm run dev`) while keeping plain `node` scripts intact.
- Extract `npm_lifecycle_event`, `npm_config_user_agent`, `npm_execpath`, and `npm_package_json` from `KERN_PROCARGS2` as a zero-subprocess fallback when the parent runner is unreachable (detached, reparented, or `exec`'d).
- Keep all resolution in-process via `sysctl` / `libproc` without spawning external tools (`ps`, `lsof`).

**Non-Goals:**
- Changing popover UI layout or `ListeningPort.processName` classification tiers.
- Parsing arbitrary multi-line shell scripts or non-`-c` subshells.
- Overriding user-configured workspace restart commands.

## Decisions

### 1. Separate hard boundaries from conditional shell boundaries in `ProcessTreeResolver`
- **Choice**: Split `boundaryNames` into hard boundaries (`launchd`, `login`, `sshd`, `tmux`, `screen`, terminals, IDEs, `DevBarApp`, `.app/Contents/MacOS/` GUI apps) and shell names (`sh`, `bash`, `zsh`, `fish`, `nu`, `pwsh`).
- **Behavior**: A shell is treated as an **intermediate script subshell** (walk-through) only when:
  1. Its `commandLine` contains an inline command flag token (`-c`, `-lc`, `-ic`, `-cl`, `-ci`, etc. — i.e., a token starting with `-` and not `--` whose single-letter flags include `c`), **and**
  2. Its `ppid > 1`, `ppid != selfPID`, and `lookup(ppid)` returns a non-boundary parent process.
  Otherwise, the shell is a boundary and traversal stops below it (preserving `DevBarApp → /bin/zsh -lc "npm run dev" → npm run dev` stopping at `npm run dev`, and interactive `-zsh` stopping below `-zsh`).
- **Alternative considered**: Hardcoding a whitelist of allowed parent names (`npm`, `yarn`, `pnpm`). Rejected because it misses `bun`, `make`, `turbo`, `nx`, `concurrently`, `nodemon`, and custom wrapper scripts that also use `sh -c`. Checking whether the shell's parent is non-boundary handles all runners uniformly.

### 2. Normalize node-wrapped package manager invocations
- **Choice**: Add `ProcessTreeResolver.normalizeRunnerCommand(_ command: String) -> String`.
- **Behavior**: Parse the leading tokens (respecting quoted paths). If token 0's basename is `node` (or `node<version>` / `nodejs`) and token 1's basename matches a known package-manager entrypoint:
  - `npm`, `npm-cli.js` → `npm`
  - `npx`, `npx-cli.js` → `npx`
  - `yarn`, `yarn.js`, `yarn.cjs` → `yarn`
  - `pnpm`, `pnpm.cjs`, `pnpm.mjs` → `pnpm`
  rewrite `[token0, token1]` to the canonical CLI name while keeping all remaining arguments verbatim.
- **Alternative considered**: String replacement anywhere in the command line. Rejected because it could corrupt arguments or script names; restricting to the leading `[node, <cli-script>]` pair is safe and preserves plain `node server.js` commands.

### 3. Extract `npm_*` environment variables from `KERN_PROCARGS2` as fallback
- **Choice**: Add `devbar_runner_env_t` and a combined `devbar_pid_cmdline_and_env` (or `devbar_pid_runner_env`) C helper in `CProcSupport`, exposed on `RawProcessInfo` via an optional `runnerEnvironment: RunnerEnvironment? = nil` property.
- **Behavior**:
  - In `KERN_PROCARGS2`, after reading `argc` NUL-terminated `argv` strings, continue scanning NUL-terminated `KEY=VALUE` strings until `pos >= size` or an empty string. Capture `npm_lifecycle_event`, `npm_config_user_agent`, `npm_execpath`, and `npm_package_json`.
  - In `ProcessTreeResolver.resolveRoot`, only apply the `RunnerEnvironment` fallback if:
    1. The resolved root command is not already a recognized package-manager invocation (`npm`, `yarn`, `pnpm`, `bun`, `npx`), **and**
    2. `npm_lifecycle_event` is non-empty on the resolved root or leaf process.
  - Determine manager name from `npm_config_user_agent` prefix (`pnpm/`, `yarn/`, `bun/`, `npm/`) or `npm_execpath` basename, defaulting to `npm` if `npm_lifecycle_event` is set without an explicit manager marker. Reconstruct `<manager> run <event>` (or `yarn <event>`? `<manager> run <event>` works consistently across `npm`, `yarn`, `pnpm`, and `bun`, including scripts named `start`/`test`/`dev`).
  - Prefer `dirname(npm_package_json)` as `workingDirectory` when `npm_package_json` is present and the fallback triggers.
- **Alternative considered**: Spawning `ps eww <pid>` as a subprocess. Rejected due to high per-poll overhead and unnecessary process spawning when `KERN_PROCARGS2` already contains `envp`.

## Risks / Trade-offs

- **Monorepo / workspace flags vs env fallback**: If a user runs `pnpm --filter web dev`, `apps/web`'s `node` child has `npm_lifecycle_event=dev` and `npm_package_json=/.../apps/web/package.json`. → **Mitigation**: Live process-tree traversal (Decision 1) runs first and preserves `pnpm --filter web dev` whenever the `pnpm` ancestor is alive; env fallback only runs when no package-manager ancestor was found.
- **`KERN_PROCARGS2` buffer size or cross-UID permissions**: Large environments could exceed `argmax` or fail with `EPERM` for other-UID processes. → **Mitigation**: `sysctl` already uses `KERN_ARGMAX`; failures safely leave `runnerEnvironment = nil` without affecting `devbar_pid_cmdline` or process discovery.
- **Source compatibility for `RawProcessInfo` in tests**: Adding a required parameter would break existing test call sites. → **Mitigation**: Default `runnerEnvironment: RunnerEnvironment? = nil` in `RawProcessInfo.init`.
