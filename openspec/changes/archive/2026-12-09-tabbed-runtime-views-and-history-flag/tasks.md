# Tasks

## 1. Core Models & Feature Flags

- [x] 1.1 Add `RuntimeTab` (`dev`, `docker`, `other`) with `displayName` and `systemImage` and `DevBarFeatureFlags` (`isProcessHistoryEnabled: Bool = false`, `static let default`) in `Sources/DevBarCore/Models/DomainModels.swift`; verify `swift build` succeeds.
- [x] 1.2 Add `PortClassifier.tab(for port: ListeningPort) -> RuntimeTab` and `PortClassifier.tab(for process: SystemProcess, hostPortsByPID:workspaceMatch:) -> RuntimeTab` in `Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift`, and add unit tests in `Tests/DevBarCoreTests/ProcessTreeAndClassifierTests.swift` covering Dev, Docker, and Other classification (`swift test --filter ProcessTreeAndClassifierTests`).

## 2. RuntimeStore Tab State, Projections, and History Flag

- [x] 2.1 Inject `featureFlags: DevBarFeatureFlags = .default` into `RuntimeStore`, gate `recordPortHistory(for:at:)` when `!featureFlags.isProcessHistoryEnabled`, and update `RuntimeStoreHistoryTests.swift` (verifying default-disabled history no-op and enabled-history recording with `swift test --filter RuntimeStoreHistoryTests`).
- [x] 2.2 Add `selectedPopoverTab: RuntimeTab = .dev` to `RuntimeStore`, update `popoverProjection` to filter Saved Projects (`.dev` only), Compose stacks (`.docker` only), and active ports by `selectedPopoverTab` (omitting stopped history rows when `!featureFlags.isProcessHistoryEnabled`), and update `Tests/DevBarCoreTests/RuntimeStoreFilterProjectionTests.swift` (`swift test --filter RuntimeStoreFilterProjectionTests`).
- [x] 2.3 Replace `consoleScope: ConsoleProcessScope` with `consoleTab: RuntimeTab = .dev` in `RuntimeStore`, update `consoleSavedProjects`, `consoleRuntimeLayout`, and `openConsole(...)` helpers to align `consoleTab` with the target category, and update `Tests/DevBarCoreTests/RuntimeStoreConsoleTests.swift` (`swift test --filter RuntimeStoreConsoleTests`).

## 3. UI Updates (Menu Bar Popover & Process Console Window)

- [x] 3.1 Update `Sources/DevBarApp/Views/MenuBarPopoverView.swift` to replace the `Docker` filter chip with an `M3SegmentedControl` for `store.selectedPopoverTab` (`Dev | Docker | Other`), hide `Running only` and `Clear Stopped` when `!store.featureFlags.isProcessHistoryEnabled`, and use tab-appropriate section headers (`Active Ports` / `Docker Ports` / `Other App Ports`) and empty states; verify `swift build` compiles cleanly.
- [x] 3.2 Update `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift` to bind the sidebar `M3SegmentedControl` to `$store.consoleTab` (`Dev | Docker | Other`) and update empty-state copy; verify `swift build` compiles cleanly.

## 4. Full Verification

- [x] 4.1 Run the full test suite (`./scripts/run-tests.sh` or `swift test`) and confirm all tests pass without regressions.
