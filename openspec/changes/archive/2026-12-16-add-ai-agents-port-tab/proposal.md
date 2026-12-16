# Proposal

## Why

Developers running AI coding agents and local AI tooling (such as Claude Code / Claude Desktop's `disclaimer` helper, Codex, Gemini CLI, Antigravity, Cursor, Windsurf, Copilot, OpenCode, Aider, MCP servers, and Ollama) frequently have listening ports open inside active workspaces or as background helpers. Today these ports either clutter the `Dev` tab alongside application servers (when their working directory matches a watched workspace) or get buried in `Other`, making it harder to separate actual project dev servers from AI agent processes.

## What Changes

- Add a fifth category tab (`AI`, backed by `RuntimeTab.aiAgents`) to the segmented tab navigation in both the Menu Bar Popover and the Process Console Window sidebar (`Dev`, `DB`, `AI`, `Docker`, `Other`).
- Introduce AI agent process and container classification in `PortClassifier` to recognize listening ports and processes belonging to AI coding agents, macOS AI app helpers (including wrapper helpers such as `/Applications/Claude.app/Contents/Helpers/disclaimer` invoking `claude`), MCP servers, and local AI/LLM agent runtimes (both host processes and Docker AI containers).
- Route AI agent ports, host processes, Docker AI containers, and history rows into the `AI` tab across Popover projections, Console sidebar projections, search scoping, and Console deep-link navigation while keeping Saved Projects exclusive to `Dev` and databases prioritized in `DB`.
- Add dedicated `AI` tab section header and empty-state copy in the Menu Bar Popover and Process Console Window sidebar.

## Capabilities

### New Capabilities

<!-- None: this extends the existing runtime category tabs capability rather than introducing a separate standalone capability. -->

### Modified Capabilities

- `runtime-category-tabs`: Expand the four-tab (`Dev`, `DB`, `Docker`, `Other`) categorization to five tabs (`Dev`, `DB`, `AI`, `Docker`, `Other`), define AI agent port/process/container classification precedence, exclude Saved Projects from `AI`, and route Console deep-links for AI agent items to the `AI` tab.

## Impact

- **Core Models**: `Sources/DevBarCore/Models/DomainModels.swift` (`RuntimeTab` enum cases, ordering, `displayName`, `systemImage`).
- **Classification**: `Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift` (`PortClassifier` AI agent host and container detection helpers and `tab(for:)` precedence).
- **Store & Navigation**: `Sources/DevBarCore/Store/RuntimeStore.swift` (`scopedConsoleContainers`, `historyItemTab`, `inferredConsoleTab`, `openConsole(forHistoryRow:)`, `openConsole(for:service:)`).
- **UI**: `Sources/DevBarApp/Views/MenuBarPopoverView.swift` (section title and empty state for `.aiAgents`) and `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift` (automatic 5-tab segmented picker via `RuntimeTab.allCases`).
- **Tests**: `Tests/DevBarCoreTests/DomainModelsTests.swift`, `Tests/DevBarCoreTests/ProcessTreeAndClassifierTests.swift`, `Tests/DevBarCoreTests/RuntimeStoreFilterProjectionTests.swift`, `Tests/DevBarCoreTests/RuntimeStoreConsoleTests.swift`, and `Tests/DevBarCoreTests/RuntimeStoreSavedProjectsTests.swift`.
