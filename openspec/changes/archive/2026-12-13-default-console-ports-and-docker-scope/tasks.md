# Tasks

## 1. Default Console Scope & Unit Tests

- [x] 1.1 Update `RuntimeStore.consoleScope` default from `.all` to `.portsAndContainers` in `Sources/DevBarCore/Store/RuntimeStore.swift` and verify `swift build` succeeds.
- [x] 1.2 Add an assertion in `Tests/DevBarCoreTests/RuntimeStoreConsoleTests.swift` verifying a newly initialized `RuntimeStore` has `consoleScope == .portsAndContainers` and excludes non-port processes by default, and update `Tests/DevBarCoreTests/RuntimeGroupLayoutTests.swift` to set `store.consoleScope = .all` before checking all-process sorting.

## 2. Verification

- [x] 2.1 Run `./scripts/run-tests.sh` (or `swift test`) and confirm all tests pass without regressions.
