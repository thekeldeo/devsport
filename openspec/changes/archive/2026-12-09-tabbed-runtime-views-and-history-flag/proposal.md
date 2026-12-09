# Proposal

## Why

The current list in both the Menu Bar Popover and the Process Console Window sidebar mixes live developer ports, stopped process history, Docker items, and noisy macOS application processes in a single view, making it hard to track active dev servers. Focusing the default view on user developer processes and ports (Node, npm, pnpm, yarn, bun, Python, Go, etc.), separating Docker and Other macOS app ports into dedicated tabs, and disabling process history behind a feature flag for now makes the interface clear and easy to scan.

## What Changes

- Introduce a shared 3-tab model (`Dev` as default, `Docker`, and `Other`) applied consistently to both the Menu Bar Popover and the Process Console Window sidebar.
- Classify listening ports and processes via `PortClassifier` into:
  - **Dev** (default): user dev runtimes and workspace-owned listening ports (e.g., `node`, `npm`, `pnpm`, `yarn`, `bun`, `deno`, `vite`, `python`, `go`, `ruby`, `java`, `cargo`, `php`, local databases) plus supervised processes, with Saved Projects pinned at the top of the `Dev` tab.
  - **Docker**: Docker Compose stacks, running containers, and container runtime proxy ports (`com.docker.backend`, `orbstack`, `gvproxy`, `limactl`, `vpnkit-bridge`, etc.).
  - **Other**: all remaining non-Docker listening ports from macOS apps and system services (e.g., ControlCenter, Figma, Slack, Spotify).
- Replace the Popover's `Docker` / `Running only` filter chips and the Console Window's `All | User | Ports & Docker` segmented control with the shared 3-tab segmented control (`Dev | Docker | Other`).
- Gate Process History behind a feature flag (`DevBarFeatureFlags.isProcessHistoryEnabled`, defaulting to `false`) that disables history recording, hides stopped history rows, `Clear Stopped`, and `Running only` controls, and labels the live list cleanly as `Active Ports` while preserving history code and persisted data for future re-enablement.

## Capabilities

### New Capabilities

- `runtime-category-tabs`: Shared 3-tab (`Dev`, `Docker`, `Other`) categorization, filtering, Saved Projects placement, and Console navigation tab alignment across both the Menu Bar Popover and Process Console Window sidebar.
- `process-history-feature-flag`: Feature flag gating (`DevBarFeatureFlags.isProcessHistoryEnabled`) that disables port history recording and suppresses stopped-history UI controls while keeping persisted history data and code intact for future re-enablement.

### Modified Capabilities

<!-- None: openspec/specs/ currently has no existing specs. -->

## Impact

- `Sources/DevBarCore/Models/DomainModels.swift` and `Sources/DevBarCore/Models/SavedProjectModels.swift`
- `Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift`
- `Sources/DevBarCore/Store/RuntimeStore.swift`
- `Sources/DevBarApp/Views/MenuBarPopoverView.swift`
- `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift`
- Unit tests in `Tests/DevBarCoreTests/` (`ProcessTreeAndClassifierTests.swift`, `RuntimeStoreFilterProjectionTests.swift`, `RuntimeStoreHistoryTests.swift`, `RuntimeStoreConsoleTests.swift`)
