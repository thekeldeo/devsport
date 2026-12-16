# Design

## Context

DevBar currently categorizes listening ports, host processes, and Docker containers into four `RuntimeTab` cases (`dev`, `databases`, `docker`, `other`) in `Sources/DevBarCore/Models/DomainModels.swift`, backed by classification helpers in `PortClassifier` (`Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift`) and tab-scoped projections in `RuntimeStore` (`Sources/DevBarCore/Store/RuntimeStore.swift`). Both `MenuBarPopoverView` (448pt wide) and `ProcessConsoleWindowView` (sidebar min 240pt, ideal 310pt) render the segmented tab picker dynamically from `RuntimeTab.allCases`.

See `proposal.md` for motivation and `specs/runtime-category-tabs/spec.md` for behavioral requirements.

## Goals / Non-Goals

**Goals:**
- Add `RuntimeTab.aiAgents` (`displayName = "AI"`, `systemImage = "sparkles"`) positioned between `.databases` and `.docker` so the 5-segment picker (`Dev`, `DB`, `AI`, `Docker`, `Other`) fits cleanly at minimum sidebar width.
- Classify AI coding agents, macOS AI desktop helper wrappers (notably `/Applications/Claude.app/Contents/Helpers/disclaimer --pgroup -- ".../claude"`), MCP servers, and local AI/LLM runtimes (host and Docker) deterministically into `.aiAgents`.
- Prevent false positives from user workspace paths or project names containing words like `claude`, `codex`, or `ai`.
- Keep Saved Projects exclusive to `Dev`, keep databases prioritized in `DB`, and align all Console deep-link and history routing paths with `.aiAgents`.

**Non-Goals:**
- Rewriting `ProcessTreeResolver` display names for `disclaimer` or other helper processes (keeping process naming unchanged avoids regressions across existing process tree tests).
- Adding per-agent custom SVG icons or vendor-specific badges in `ProcessIconResolver` (can be done as a follow-up if desired).
- Persisting or adding new user preferences for custom AI agent rules.

## Decisions

### 1. Enum case, label, icon, and tab order
- **Choice**: Add `case aiAgents` to `RuntimeTab` in order `[.dev, .databases, .aiAgents, .docker, .other]` with `displayName == "AI"` and `systemImage == "sparkles"`.
- **Rationale**: A 2-character label (`AI`) mirrors `DB` and avoids segment truncation in the 240pt minimum sidebar width. Placing `AI` between `DB` and `Docker` preserves existing `Dev | DB` muscle memory at the start of the segmented control while keeping `AI` ahead of container/system tabs.
- **Alternatives considered**:
  - Label `"AI Agents"` — too wide for a 5-segment macOS segmented picker inside a 240pt sidebar.
  - Placing `AI` between `Dev` and `DB` — shifts the existing `DB` tab position.

### 2. Classification precedence in `PortClassifier`
- **Choice**: Evaluate category precedence as:
  1. **Saved Project ownership** (handled in `RuntimeStore` before `PortClassifier`): always `.dev`.
  2. **Docker containers (`.composeService`)**: `isDatabasePort` → `.databases`, else `isAIAgentPort` → `.aiAgents`, else `.docker`.
  3. **Container runtime proxies (`isDockerPort`)**: `.docker`.
  4. **Host databases (`isHostDatabaseProcess`)**: `.databases`.
  5. **Host AI agents (`isHostAIAgentProcess`)**: `.aiAgents` — checked **before** `port.tier == .systemNoise` and before returning `.dev`.
  6. **Remaining system noise (`port.tier == .systemNoise`)**: `.other`.
  7. **Everything else (workspace-owned, unattached dev runtimes, supervised non-DB/non-AI)**: `.dev`.
- **Rationale**:
  - Checking `isHostAIAgentProcess` before `.dev` ensures workspace-scoped AI agents (like Claude Code running inside `/Users/.../Work/dmg-api`, which has `workspaceMatch != nil` and `tier == .workspaceOwned`) move out of `Dev` into `AI`.
  - Checking `isHostAIAgentProcess` before `.other` ensures background AI desktop apps and local AI runtimes (which have `workspaceMatch == nil` and `tier == .systemNoise`) move out of `Other` into `AI`.
  - Checking `isHostDatabaseProcess` / `isDatabaseContainer` before AI ensures vector databases like `qdrant` remain in `DB`.

### 3. Structured host AI agent detection (`isHostAIAgentProcess`)
- **Choice**: Combine four targeted, low-false-positive checks on `(name, executablePath, commandLine)` (never inspecting `workingDirectory`):
  1. **Exact binary names** (applied to `lastPathComponent(executablePath)` and `name`, plus the leading executable token of `commandLine` after env assignments and wrapper unwrapping):
     `claude`, `claude-code`, `codex`, `codex-cli`, `codex-app-server`, `gemini`, `gemini-cli`, `opencode`, `aider`, `goose`, `goosed`, `cursor-agent`, `cursor-server`, `copilot-agent`, `copilot-language-server`, `ollama`, `llama-server`, `llama-cli`, `lms`, `lmstudio`, `litellm`, `vllm`, `local-ai`, `openclaw`, `openhands`, `fastmcp`, `mcp-proxy`, `mcp-remote`, `supergateway`, `kiro`, `droid`, `amp`, `codeium_language_server`.
     Also prefix match `language_server_macos` (Antigravity / Windsurf / Codeium language server binaries such as `language_server_macos_arm`).
  2. **macOS AI application bundle / support path markers** (applied to `executablePath` only, or to the unwrapped target executable path inside `commandLine`):
     `/applications/claude.app/`, `/application support/claude/`, `/applications/codex.app/`, `/applications/cursor.app/`, `/applications/windsurf.app/`, `/applications/antigravity.app/`, `/applications/lm studio.app/`, `/applications/jan.app/`, `/applications/kiro.app/`.
     This directly catches `/Applications/Claude.app/Contents/Helpers/disclaimer` without matching generic macOS `disclaimer` processes from unrelated apps.
  3. **Wrapper unwrapping for `commandLine`**:
     - Unwrap `disclaimer` wrapper invocations (`...disclaimer ... -- <target> ...`) by scanning past `--` to inspect `<target>`'s basename and path.
     - Unwrap runtime/package launchers (`node`, `npx`, `bun`, `bunx`, `pnpm`, `yarn`, `npm`, `uv`, `uvx`, `python`, `python3`) to inspect the first non-flag script/package token for known AI agent binaries or packages.
  4. **Explicit package/module markers in `commandLine`** (checked against command tokens, not arbitrary cwd):
     `@anthropic-ai/claude-code`, `@openai/codex`, `@google/gemini-cli`, `@github/copilot`, `@modelcontextprotocol/`, `@sourcegraph/amp`, `@opencode-ai/`, `@kilocode/`, `claude-code`, `mcp-server`, `fastmcp`, `mlx_lm.server`, `vllm.entrypoints`, `open-webui`, `openhands`.
- **Rationale**: Token-aware and path-scoped matching catches real-world invocations (including Electron helpers, `npx @modelcontextprotocol/...`, `python -m vllm.entrypoints...`, and `Claude.app/Contents/Helpers/disclaimer`) while preventing false positives when a developer runs `node server.js` inside `/Users/dev/claude-clone`.

### 4. Docker AI container detection (`isAIAgentContainer`)
- **Choice**: Mirror `isDatabaseContainer(serviceName:imageName:publishedPorts:)`:
  - Unambiguous local AI ports: `[11434]` (Ollama).
  - Container image tokens (after stripping registry & tag): `ollama`, `open-webui`, `openwebui`, `vllm`, `litellm`, `localai`, `openhands`, `anythingllm`, `librechat`, `lobechat`, `flowise`, `langflow`.
  - Container service name tokens: `ollama`, `open-webui`, `openwebui`, `vllm`, `litellm`, `localai`, `openhands`, `anythingllm`, `mcp`, `mcp-server`, `mcp-proxy`.
- **Rationale**: Reuses the exact container classification pattern already established for `DB`, keeping `RuntimeStore.scopedConsoleContainers()`, `historyItemTab(for:)`, `inferredConsoleTab(for:)`, `openConsole(forHistoryRow:)`, and `openConsole(for:service:)` symmetric and easy to maintain.

## Risks / Trade-offs

- **[Risk] Generic `disclaimer` helper from a non-AI macOS app** → Mitigation: Never classify `disclaimer` by process name alone; only classify it as `.aiAgents` when its `executablePath` is under a recognized AI `.app` bundle (e.g., `/Applications/Claude.app/`) or its unwrapped `-- <target>` argument matches an AI agent binary/path.
- **[Risk] Node/Python app in a workspace named after an AI tool (e.g., `claude-clone`)** → Mitigation: Never inspect `workingDirectory`; only match executable basenames, macOS AI `.app` bundle paths, and explicit AI package/module tokens in the command invocation.
- **[Risk] Emerging AI agents not yet in the static list** → Mitigation: Centralize all AI agent binary names, bundle markers, package markers, and container tokens in `PortClassifier` so new agents can be added in one place with unit tests.
- **[Risk] Existing unit tests asserting `RuntimeTab.allCases` or exhaustive `switch`** → Mitigation: Update `DomainModelsTests` and any exhaustive switches across `DevBarCore` and `DevBarApp` so all 5 cases are handled cleanly.
