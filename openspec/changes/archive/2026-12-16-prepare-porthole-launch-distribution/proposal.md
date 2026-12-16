# Proposal

## Why

Porthole (`v0.1.0`) is functional as a local macOS build, but pre-launch distribution, media, and brand alignment gaps will cause severe drop-off on public launch: the current DMG is ad-hoc signed (triggering the macOS Sequoia+ Gatekeeper wall and blocking official `homebrew/cask`), `./scripts/demo-sandbox.sh` merges Node stdout/stderr and omits database/Docker fixtures needed to capture real product media, repository links and packaging metadata still reference `thekeldeo/dev-bar`, and exports lack subtle product-led attribution hooks. Resolving these blockers in this repository—and documenting the exact handoff boundary for `porthole-website` and external release infrastructure—prepares Porthole for a trustworthy public launch.

## What Changes

- **Developer ID signing, Hardened Runtime, notarization, and Homebrew distribution**:
  - Update `scripts/bundle-app.sh` and `scripts/package-dmg.sh` to support Apple Developer ID code signing with Hardened Runtime (`--options runtime`), required entitlements (`com.apple.security.automation.apple-events` for Terminal/iTerm2 AppleEvents and `NSAppleEventsUsageDescription` in `Resources/Info.plist`), DMG signing, `xcrun notarytool` notarization, and stapling—while preserving a transparent, documented ad-hoc fallback when Developer ID credentials are absent in staged/local builds.
  - Add a GitHub Actions release workflow (`.github/workflows/release.yml`) that runs tests, builds/bundles `Porthole.app`, packages/signs/notarizes `Porthole-v<version>.dmg` and `Porthole.dmg` (when secrets are configured), prints SHA-256 checksums, publishes GitHub Release assets, and optionally updates a custom Homebrew tap (`thekeldeo/homebrew-tap`).
  - Update `packaging/homebrew/Casks/porthole.rb` to target `https://github.com/thekeldeo/porthole`, include clean `sha256` release wiring and `zap` paths (`~/Library/Application Support/DevBar`, `~/Library/Application Support/Porthole`, `~/Library/Preferences/com.thekeldeo.devbar.plist`), and document both the interim custom tap (`brew install --cask thekeldeo/tap/porthole`) and official `homebrew/homebrew-cask` graduation path.
- **Demo sandbox verification & real launch media pipeline**:
  - Fix `./scripts/demo-sandbox.sh` so external Node demo processes separate FD 1 stdout and FD 2 stderr (`-stdout.log` / `-stderr.log`) rather than `2>&1` (aligning with `node-app-output` isolation), enrich `api-server.mjs` with realistic mixed JSON/SQL/Prisma/stack-trace output, auto-detect Docker/OrbStack to spin up a demo Compose stack (`postgres`, `redis`, `web`) with graceful fallback when Docker is unavailable, and stage a demo `mprocs.yaml` + Notes sample snippet so all 5 launch screenshots and the 30s demo video can be captured reliably.
  - Enhance `./scripts/encode-demo.sh` and add a media staging/verification helper so a single capture workflow produces the compressed GitHub README animation (`docs/media/demo-v0.1.0.gif`), the 30s hero MP4/WebM/poster (`demo-v0.1.0.mp4`, `demo-v0.1.0.webm`, `demo-poster-v0.1.0.jpg`), and verifies the 5 Retina screenshots (`shot-menubar-worktrees.png`, `shot-databases-tab.png`, `shot-console-live-logs.png`, `shot-notes-ai-export.png`, `shot-saved-projects-docker.png`) for both `docs/media/` and `../porthole-website/public/`.
- **Brand & repository alignment (`dev-bar` → `porthole`)**:
  - Align `README.md`, `packaging/homebrew/Casks/porthole.rb`, scripts, and docs to `https://github.com/thekeldeo/porthole` and `https://porthole.app`.
  - Upgrade `README.md` with category-qualified positioning (`"Porthole — Localhost Port & Log Console for macOS"`), release/platform/license/Homebrew badges, top demo animation/screenshot showcase (`docs/media/`), Homebrew + DMG install instructions (including transparent Gatekeeper fallback note until notarized), and add a repository `LICENSE` file.
  - Preserve `com.thekeldeo.devbar` bundle identifier, `DevBarApp` executable, `com.thekeldeo.devbar.preferences.v1` defaults key, `Application Support/DevBar` notes directory, and `DevBarCore`/`DevBarApp` Swift targets per `app-branding`.
- **Optional PLG export attribution & cross-repo handoff scope**:
  - Add an opt-out preference (`includeExportAttribution: Bool = true` on `AppPreferences`, surfaced in `SettingsView` under `Tools & Startup`) that prepends `# Generated with Porthole (https://porthole.app) — open in Porthole for 1-click Start All` to exported `mprocs.yaml` (`MprocsConfigCodec`) and inserts a subtle metadata comment (`<!-- Captured via Porthole Console (...) -->`) inside `Copy for AI` / `Export to AI…` Markdown output (`AILogExportService`) after the `# Porthole Log Context` / `# Porthole Console Notes` heading.
  - Define and deliver a clean cross-repo handoff checklist (`docs/LAUNCH_HANDOFF.md`) detailing the exact updates needed in `porthole-website` (`site.ts`, `Hero.astro` Homebrew pill + Gatekeeper/build-from-source note, `BaseLayout.astro` JSON-LD, guide CTAs, media sync) and external GitHub/Homebrew repo setup.

## Capabilities

### New Capabilities
- `release-signing-and-distribution`: Defines reproducible macOS `.app`/`.dmg` code signing (Hardened Runtime + AppleEvents entitlement), notarization/stapling with transparent staged fallback, GitHub Actions release automation, and Homebrew Cask distribution (`thekeldeo/tap/porthole` and `homebrew/homebrew-cask` readiness).
- `demo-sandbox-and-media`: Defines the deterministic `./scripts/demo-sandbox.sh` runtime environment (worktree Node services with isolated stdout logs, optional Docker/OrbStack Compose database stack, and demo `mprocs.yaml`/Notes fixture) and the `./scripts/encode-demo.sh` media generation and verification workflow for GitHub README and `porthole-website`.

### Modified Capabilities
- `app-branding`: Aligns external repository identity (`thekeldeo/dev-bar` → `thekeldeo/porthole`), category-qualified README positioning, badges, launch media showcase, `LICENSE`, and `Info.plist` `NSAppleEventsUsageDescription` while preserving `com.thekeldeo.devbar` and legacy storage compatibility.
- `saved-projects`: Adds optional (enabled by default, opt-out via Settings) Porthole attribution header comment on exported `mprocs.yaml` configurations while preserving round-trip `mprocs.yaml` import/export behavior.
- `enhanced-log-viewer`: Adds optional (enabled by default, opt-out via Settings) subtle HTML attribution metadata in `Copy for AI` and `Export to AI…` Markdown exports after the document's `# Porthole ...` H1 heading.

## Impact

- **Build, signing, & CI/CD**: `Resources/Info.plist`, `Resources/Porthole.entitlements` (new), `scripts/bundle-app.sh`, `scripts/package-dmg.sh`, `.github/workflows/release.yml` (new), `packaging/homebrew/Casks/porthole.rb`, `LICENSE` (new).
- **Demo & media scripts**: `scripts/demo-sandbox.sh`, `scripts/encode-demo.sh`, `scripts/verify-launch-media.sh` (new), `docs/media/` (target directory for README GIF & screenshots).
- **Swift core & UI**: `Sources/DevBarCore/Models/DomainModels.swift` (`AppPreferences.includeExportAttribution`), `Sources/DevBarCore/Persistence/MprocsConfigCodec.swift`, `Sources/DevBarCore/Tools/AILogExportService.swift`, `Sources/DevBarCore/Store/RuntimeStore.swift`, `Sources/DevBarApp/Views/SettingsView.swift`, and unit tests (`Tests/DevBarCoreTests/MprocsConfigCodecTests.swift`, `Tests/DevBarCoreTests/AILogExportServiceTests.swift`, `Tests/DevBarCoreTests/RuntimeStorePreferencesTests.swift`, `Tests/DevBarCoreTests/RuntimeStoreSavedProjectsTests.swift`).
- **Documentation & cross-repo handoff**: `README.md`, `docs/LAUNCH_HANDOFF.md` (new checklist/handoff guide scoping `porthole-website` and GitHub/tap changes without editing outside this repository).
