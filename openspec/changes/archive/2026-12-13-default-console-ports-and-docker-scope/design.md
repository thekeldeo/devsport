# Design

## Context

See `proposal.md` for motivation and `specs/console-scope-default/spec.md` for requirements.

Currently in `Sources/DevBarCore/Store/RuntimeStore.swift`, `consoleScope` is initialized to `.all`:
```swift
public var consoleScope: ConsoleProcessScope = .all
```
`ProcessConsoleWindowView` binds its segmented `Picker("Scope", selection: $store.consoleScope)` directly to this property.

## Goals / Non-Goals

**Goals:**
- Default `RuntimeStore.consoleScope` to `.portsAndContainers` (`"Ports & Docker"`).
- Keep all existing `ConsoleProcessScope` cases and segmented picker ordering (`All`, `User`, `Ports & Docker`) intact.
- Update affected unit tests and add a dedicated default-scope assertion.

**Non-Goals:**
- Persisting `consoleScope` in `AppPreferences` across app restarts (only the initial in-memory default changes).
- Changing `MenuBarPopoverView` Docker filtering behavior (already handled by `showDockerItems`).

## Decisions

### 1. Default `RuntimeStore.consoleScope` to `.portsAndContainers`
- **Decision**: Change `public var consoleScope: ConsoleProcessScope = .portsAndContainers` in `Sources/DevBarCore/Store/RuntimeStore.swift`.
- **Rationale**: Minimal, single-line change that immediately surfaces port-listening processes, supervised processes, and Docker containers when opening the Process Log Console without modifying `ConsoleProcessScope.allCases` UI order.
- **Alternatives Considered**: Persisting the last-selected console scope in `AppPreferences` — deferred because the request only asks for `Ports & Docker` as the default.

### 2. Test Alignment
- **Decision**: Add an assertion in `Tests/DevBarCoreTests/RuntimeStoreConsoleTests.swift` verifying a newly created `RuntimeStore` starts with `store.consoleScope == .portsAndContainers` and excludes non-port background processes. Update `Tests/DevBarCoreTests/RuntimeGroupLayoutTests.swift` (around line 372, where it checks all-process sorting including non-port Chrome helper processes) to explicitly set `store.consoleScope = .all`.
- **Rationale**: Keeps existing all-process grouping/sorting coverage intact while explicitly testing the new default.

## Risks / Trade-offs

- **Existing tests assuming `.all` default**: Any test creating a `RuntimeStore` and inspecting `consoleRuntimeLayout` for non-port processes without setting `consoleScope = .all` will see only port-owning processes. → Mitigation: Audited all `consoleRuntimeLayout` references in `Tests/DevBarCoreTests/`; only `RuntimeGroupLayoutTests.swift` relies on non-port processes without setting `consoleScope`, and will be updated explicitly.
