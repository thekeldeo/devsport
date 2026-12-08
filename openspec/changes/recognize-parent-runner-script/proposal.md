# Proposal

## Why

Currently `ProcessTreeResolver.resolveRoot` treats all shells (`sh`, `bash`, `zsh`, etc.) as unconditional process-tree boundaries. Because `npm`, `yarn`, `pnpm`, and similar runners execute `package.json` scripts through an intermediate `sh -c "<script>"` subshell, DevBar stops walking at the child `node` process (e.g., `node .../next dev` or `next-server`) instead of the actual parent runner (`npm run dev`, `yarn dev`, `pnpm dev`). Saving or restarting that process later fails because the internal child command lacks the package manager's script context, `node_modules/.bin` PATH, or workspace flags.

## What Changes

- Update `ProcessTreeResolver.resolveRoot` in `Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift` to walk past non-interactive intermediate script subshells (`sh -c`, `bash -c`, `zsh -c`, etc.) when their parent is a non-boundary runner process, while still stopping at interactive terminal shells and boundary-launched shells (e.g., `DevBarApp`, `launchd`, terminals, IDEs).
- Normalize node-wrapped package manager command lines (e.g., `/.../node /.../npm-cli.js run dev` → `npm run dev`, `node .../yarn.js dev` → `yarn dev`, `node .../pnpm.cjs dev` → `pnpm dev`, `bun run dev`).
- Extend `CProcSupport` (`Sources/CProcSupport/include/CProcSupport.h` and `Sources/CProcSupport/CProcSupport.c`) and `PortProbe` (`Sources/DevBarCore/Runtime/PortProbe.swift`) to extract package-manager environment variables (`npm_lifecycle_event`, `npm_config_user_agent`, `npm_execpath`, `npm_package_json`) from `KERN_PROCARGS2` as a fallback/enrichment when the parent runner exited, detached, or used `exec`, reconstructing `<manager> run <script>` (or `yarn <script>`) and its project working directory (`dirname(npm_package_json)`).
- Preserve existing user-configured workspace restart command overrides as highest priority.
- Add comprehensive unit tests in `Tests/DevBarCoreTests/ProcessTreeAndClassifierTests.swift` covering `npm`, `yarn`, `pnpm`, `bun`, nested `sh -c` subshells, node-wrapped CLI paths, detached/env-fallback processes, and interactive/boundary shell stopping behavior.

## Capabilities

### New Capabilities
- `parent-runner-resolution`: Accurately resolve parent package-manager and script-runner commands and working directories across intermediate subshells and `KERN_PROCARGS2` environment metadata.

### Modified Capabilities
<!-- None: openspec/specs/ has no existing specs yet -->

## Impact

- `Sources/CProcSupport/include/CProcSupport.h`
- `Sources/CProcSupport/CProcSupport.c`
- `Sources/DevBarCore/Runtime/PortProbe.swift`
- `Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift`
- `Tests/DevBarCoreTests/ProcessTreeAndClassifierTests.swift`
