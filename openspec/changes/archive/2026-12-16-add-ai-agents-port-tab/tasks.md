# Tasks

## 1. Domain Model (`RuntimeTab`)

- [x] 1.1 Add `case aiAgents` to `RuntimeTab` in `Sources/DevBarCore/Models/DomainModels.swift` with order `[.dev, .databases, .aiAgents, .docker, .other]`, `displayName == "AI"`, and `systemImage == "sparkles"`, and update `Tests/DevBarCoreTests/DomainModelsTests.swift` to assert the 5 cases, display name, and SF Symbol (verify with `swift test --filter DomainModelsTests`).

## 2. AI Agent Classification (`PortClassifier`)

- [x] 2.1 Add `isHostAIAgentProcess(name:executablePath:commandLine:)`, `isAIAgentContainer(serviceName:imageName:publishedPorts:)`, and `isAIAgentPort(_:)` to `PortClassifier` in `Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift`, covering known AI coding agents, macOS AI desktop helper wrappers (including `/Applications/Claude.app/Contents/Helpers/disclaimer --pgroup -- ".../claude"`), MCP servers, and local AI/LLM host and container runtimes without matching arbitrary `workingDirectory` paths.
- [x] 2.2 Update `PortClassifier.tab(for port:)` and `PortClassifier.tab(for process:hostPortsByPID:workspaceMatch:)` in `Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift` so `.aiAgents` is evaluated after `.docker` proxies and `.databases` and before `.other` and `.dev`, and add unit tests in `Tests/DevBarCoreTests/ProcessTreeAndClassifierTests.swift` covering Claude `disclaimer` wrapper in a workspace, CLI/desktop AI agents, MCP servers, local LLM host/Docker containers, database precedence over AI, and non-AI dev servers in AI-named workspace directories (verify with `swift test --filter ProcessTreeAndClassifierTests`).

## 3. Store Projections and Console Navigation (`RuntimeStore`)

- [x] 3.1 Update `scopedConsoleContainers()`, `historyItemTab(for:)`, `inferredConsoleTab(for:)`, `openConsole(forHistoryRow:)`, and `openConsole(for:service:)` in `Sources/DevBarCore/Store/RuntimeStore.swift` so Docker AI containers, host AI processes, and AI history items route to and filter under `.aiAgents` while keeping Saved Projects exclusive to `.dev`.
- [x] 3.2 Add unit tests in `Tests/DevBarCoreTests/RuntimeStoreFilterProjectionTests.swift`, `Tests/DevBarCoreTests/RuntimeStoreConsoleTests.swift`, and `Tests/DevBarCoreTests/RuntimeStoreSavedProjectsTests.swift` verifying Popover `.aiAgents` projection and search scoping, Console sidebar `.aiAgents` filtering (host + Docker AI), deep-link tab alignment to `.aiAgents`, and omission of Saved Projects from `.aiAgents` (verify with `swift test --filter "RuntimeStoreFilterProjectionTests|RuntimeStoreConsoleTests|RuntimeStoreSavedProjectsTests"`).

## 4. Popover and Console UI

- [x] 4.1 Update `MenuBarPopoverView.swift` (`historyOrPortsSectionTitle` returning `"AI Agent Ports"` and `emptyTabState` for `.aiAgents` with `"sparkles"` icon and descriptive copy) and confirm `ProcessConsoleWindowView.swift` renders all five `RuntimeTab.allCases` segments and `.aiAgents` empty state cleanly (verify with `swift build`).

## 5. Full Verification

- [x] 5.1 Run the full test suite (`swift test`) and debug build (`swift build`) to confirm all targets compile cleanly and all tests pass without regressions.
