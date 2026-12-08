# Tasks

## 1. CProcSupport Environment Extraction

- [x] 1.1 Define `devbar_runner_env_t` and `devbar_pid_cmdline_and_env` in `Sources/CProcSupport/include/CProcSupport.h` and implement `envp` parsing after `argv` in `KERN_PROCARGS2` inside `Sources/CProcSupport/CProcSupport.c` to extract `npm_lifecycle_event`, `npm_config_user_agent`, `npm_execpath`, and `npm_package_json`. Verify the C target compiles with `swift build`.

## 2. PortProbe Model & Capture

- [x] 2.1 Add `RunnerEnvironment` struct and optional `runnerEnvironment: RunnerEnvironment? = nil` property to `RawProcessInfo` in `Sources/DevBarCore/Runtime/PortProbe.swift`, and populate it in `PortProbe.readProcessInfo(pid:)` via `devbar_pid_cmdline_and_env`. Verify existing `swift build` and `PortProbeTests` pass without breaking existing `RawProcessInfo` initializers.

## 3. ProcessTreeResolver Subshell Traversal, Normalization & Env Fallback

- [x] 3.1 Update `ProcessTreeResolver` in `Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift` to separate hard boundaries from shell names and walk past intermediate `-c` script subshells (`sh -c`, `bash -c`, `zsh -c`, etc.) when their parent is non-boundary, while still stopping at interactive shells and boundary-launched shells.
- [x] 3.2 Implement `ProcessTreeResolver.normalizeRunnerCommand(_:)` in `Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift` to rewrite node-wrapped `npm`/`npx`/`yarn`/`pnpm` invocations to clean CLI commands while leaving plain `node` commands unchanged.
- [x] 3.3 Implement `RunnerEnvironment` fallback in `ProcessTreeResolver.resolveRoot` when the resolved command is not already a package-manager command and `npm_lifecycle_event` is present, reconstructing `<manager> run <event>` and using `dirname(npm_package_json)` as `workingDirectory` when available.

## 4. Unit Tests & Verification

- [x] 4.1 Add unit tests in `Tests/DevBarCoreTests/ProcessTreeAndClassifierTests.swift` covering `npm` (`sh -c`), `yarn` (`node .../yarn.js`), `pnpm`, `bun`, boundary-launched `DevBarApp → /bin/zsh -lc "pnpm dev"`, interactive `-zsh` boundary, plain `node server.js` preservation, detached/reparented `RunnerEnvironment` fallback, live ancestor precedence (`pnpm --filter web dev`), and workspace restart-command override precedence.
- [x] 4.2 Run `./scripts/run-tests.sh` (or `swift test`) and verify all tests in `DevBarCoreTests` pass.
