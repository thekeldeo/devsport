# Proposal

## Why

Opening the Process Log Console currently defaults `consoleScope` to `.all`, flooding the sidebar with every macOS system process instead of focusing on developer-relevant listening ports and Docker containers. Defaulting to `Ports & Docker` (`.portsAndContainers`) gives developers a clean, immediately actionable view while keeping `User` and `All` one click away.

## What Changes

- Change `RuntimeStore.consoleScope` default value from `.all` to `.portsAndContainers` (`"Ports & Docker"`).
- Add an explicit test verifying that a newly initialized `RuntimeStore` defaults `consoleScope` to `.portsAndContainers`, and update existing all-process layout sorting tests to set `store.consoleScope = .all` explicitly.

## Capabilities

### New Capabilities
- `console-scope-default`: Process Log Console defaults to the `Ports & Docker` scope on launch while still allowing users to switch to `User` or `All`.

### Modified Capabilities

## Impact

- `Sources/DevBarCore/Store/RuntimeStore.swift`
- `Tests/DevBarCoreTests/RuntimeStoreConsoleTests.swift`
- `Tests/DevBarCoreTests/RuntimeGroupLayoutTests.swift`
