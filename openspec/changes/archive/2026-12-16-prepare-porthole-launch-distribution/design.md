# Design

## Context

See [proposal.md](proposal.md) for the launch blockers and scope. Key codebase constraints observed in this repository:

- `Resources/Info.plist` uses `CFBundleIdentifier = com.thekeldeo.devbar` and `CFBundleExecutable = DevBarApp`; `openspec/specs/app-branding/spec.md` explicitly requires preserving `com.thekeldeo.devbar`, `com.thekeldeo.devbar.preferences.v1` (`PreferencesStore`), and `Application Support/DevBar` (`LogNotesStore`) for upgrade continuity.
- `ExternalToolService` spawns `/usr/bin/osascript` to launch commands inside `Terminal.app` and `iTerm.app`. Under Hardened Runtime (`--options runtime`), AppleEvents automation requires `com.apple.security.automation.apple-events` in entitlements and `NSAppleEventsUsageDescription` in `Info.plist`.
- `ProcessLogService` enforces `node-app-output` isolation (`stdoutOnly == true` for Node/npm processes): external processes only tail a log file automatically when FD 1 (`stdout`) points to a separate regular file from FD 2 (`stderr`). `scripts/demo-sandbox.sh` currently merges streams via `2>&1`, causing Porthole to show `"Stdout unavailable..."` instead of live logs until relaunched.
- `porthole-website` lives in a sibling repository (`../porthole-website`) outside this repository's OpenSpec edit boundary (`allowedEditRoots`). Changes to `porthole-website` (`site.ts`, `Hero.astro`, `BaseLayout.astro`, guide CTAs) and external GitHub/tap settings must be cleanly specified as a handoff contract rather than edited directly from this change.

## Goals / Non-Goals

**Goals:**
- Support full Apple Developer ID signing, Hardened Runtime, notarization, and stapling in `scripts/bundle-app.sh`, `scripts/package-dmg.sh`, and `.github/workflows/release.yml`, with a transparent ad-hoc fallback when Apple credentials are absent.
- Align Homebrew distribution (`packaging/homebrew/Casks/porthole.rb`) and external links to `https://github.com/thekeldeo/porthole`, supporting an immediate custom tap (`thekeldeo/tap/porthole`) before graduating to official `homebrew/homebrew-cask`.
- Make `./scripts/demo-sandbox.sh`, `./scripts/encode-demo.sh`, and a new media verification helper produce real launch assets (`docs/media/demo-v0.1.0.gif`, `shot-*.png`, and `../porthole-website/public/` MP4/WebM/JPG/PNGs) with zero manual workarounds.
- Add opt-out PLG export attribution (`AppPreferences.includeExportAttribution = true`) to `mprocs.yaml` and `Copy for AI` / Notes AI Markdown exports without breaking existing round-trip or heading invariants.
- Deliver a concrete cross-repo handoff specification (`docs/LAUNCH_HANDOFF.md`) for `porthole-website` and GitHub/Homebrew repo administration.

**Non-Goals:**
- Renaming internal Swift modules (`DevBarCore`, `DevBarApp`, `DevBarCoreTests`), `CFBundleIdentifier` (`com.thekeldeo.devbar`), `PreferencesStore` keys, or `LogNotesStore` paths.
- Directly modifying files inside `../porthole-website` or performing external GitHub repository rename / Apple Developer enrollment during this change's `apply` phase (handled via `docs/LAUNCH_HANDOFF.md` and local media sync script when the sibling directory exists).
- Enabling App Sandbox (incompatible with inspecting user processes via `proc_pidinfo`, `lsof`, `git`, `docker`, and launching user terminals).

## Decisions

### 1. Signing & Notarization Pipeline with Staged Fallback
- **Choice**: Parameterize `scripts/bundle-app.sh` and `scripts/package-dmg.sh` via environment variables (`APPLE_DEVELOPER_IDENTITY`, `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER_ID`, `APPLE_NOTARY_PRIVATE_KEY` or `APPLE_NOTARY_KEYCHAIN_PROFILE`, plus strict flags `PORTHOLE_REQUIRE_DEVELOPER_ID=1` / `PORTHOLE_REQUIRE_NOTARIZATION=1`).
- **Entitlements**: Create `Resources/Porthole.entitlements` containing only `com.apple.security.automation.apple-events = true` (no JIT, no App Sandbox). Add `NSAppleEventsUsageDescription` to `Resources/Info.plist`.
- **Bundle & DMG flow**:
  1. `bundle-app.sh` builds `DevBarApp`, copies `Porthole.app` contents, and if `APPLE_DEVELOPER_IDENTITY` is set (or a single `Developer ID Application:` cert is auto-detected when `PORTHOLE_USE_DEVELOPER_ID=1`), signs `Contents/MacOS/DevBarApp` and `Porthole.app` with `--options runtime --timestamp --entitlements Resources/Porthole.entitlements` and runs `codesign --verify --deep --strict`. Otherwise it signs ad-hoc (`-`) and prints a prominent warning.
  2. `package-dmg.sh` builds `Porthole-v<version>.dmg`, signs it when `APPLE_DEVELOPER_IDENTITY` is set, submits via `xcrun notarytool submit ... --wait`, runs `xcrun stapler staple`, validates with `xcrun stapler validate` and `spctl -a -t open --context context:primary-signature -v`, copies the stapled DMG to `Porthole.dmg`, and writes `SHA256SUMS.txt`. When notarization secrets are absent, it skips notarization with a clear warning instead of failing local dev packaging.
- **CI Workflow (`.github/workflows/release.yml`)**: Runs `./scripts/run-tests.sh` on `macos-15`, conditionally imports `APPLE_CERTIFICATE_P12_BASE64` into an ephemeral keychain (cleaned up in `always()`), runs `bundle-app.sh` + `package-dmg.sh`, publishes `Porthole-v<version>.dmg`, `Porthole.dmg`, and `SHA256SUMS.txt` to GitHub Releases with status-aware release notes (notarized vs staged ad-hoc Gatekeeper guidance), and optionally updates `thekeldeo/homebrew-tap` when `HOMEBREW_TAP_TOKEN` is configured.
- **Alternative considered**: Requiring notarization unconditionally in CI/scripts. Rejected because it blocks staged pre-enrollment releases and local contributor builds.

### 2. Two-Stage Homebrew Distribution (`thekeldeo/tap/porthole` → `homebrew/homebrew-cask`)
- **Choice**: Align `packaging/homebrew/Casks/porthole.rb` immediately to `https://github.com/thekeldeo/porthole/releases/download/v#{version}/Porthole-v#{version}.dmg`, set `homepage "https://porthole.app"` (or `https://github.com/thekeldeo/porthole`), retain `zap trash:` for both `DevBar` and `Porthole` support paths plus `com.thekeldeo.devbar.plist`, and include a `caveats` notice when unnotarized so users installing via custom tap `brew install --cask --no-quarantine thekeldeo/tap/porthole` know why. Once notarized and past Homebrew's notability bar (~75+ stars), remove `caveats` and submit to `homebrew/homebrew-cask`.
- **Alternative considered**: Waiting until `homebrew/homebrew-cask` acceptance before providing any `brew` command. Rejected because engineers abandon `.dmg`-only sites on HN/Reddit without a copyable `brew` path.

### 3. Demo Sandbox Isolation & Media Sync (`demo-sandbox.sh`, `encode-demo.sh`, `verify-launch-media.sh`)
- **Choice**:
  - Split stdout and stderr redirects in `scripts/demo-sandbox.sh` (`>> "$DEMO_ROOT/logs/<svc>-stdout.log" 2>> "$DEMO_ROOT/logs/<svc>-stderr.log"`) so `ProcessLogService`'s `stdoutOnly` check discovers FD 1 immediately for all 3 Node demo servers (`:5173`, `:5174`, `:8080`).
  - Seed immediate initial log lines in `api-server.mjs` (INFO, JSON, SQL, Prisma, WARN, ERROR stack trace) before the 1.8s interval so the Console is populated right when opened.
  - Generate `/tmp/porthole-demo/docker/docker-compose.yml` (`postgres:16-alpine`, `redis:7-alpine`, `nginx:alpine`) with dynamic conflict-safe host port binding (`5432`/`5433`, `6379`/`6380`, `8088`/`8089`). Auto-detect `docker info >/dev/null 2>&1`: if running, start Compose detached (`docker compose -p porthole-demo up -d`); if offline, skip cleanly and print instructions. `stop` runs `docker compose -p porthole-demo down --remove-orphans` when present.
  - Generate `/tmp/porthole-demo/mprocs.yaml` (pointing at the 3 Node processes) and `/tmp/porthole-demo/notes-sample.txt` (full mixed JSON/SQL/ORM/stack sample matching `README.md`) so `shot-saved-projects-docker.png` and `shot-notes-ai-export.png` require zero manual typing.
  - Extend `scripts/encode-demo.sh` to generate both `demo-v<version>.{mp4,webm}` + `demo-poster-v<version>.jpg` (for `../porthole-website/public/media` or `PORTHOLE_WEBSITE_MEDIA_DIR`) AND a palette-optimized `docs/media/demo-v<version>.gif` (12 fps, 1200px wide, target <= 8 MB) for `README.md`.
  - Add `scripts/verify-launch-media.sh` (with optional `--sync-website`) to validate that `docs/media/demo-v0.1.0.gif` and all 5 `shot-*.png` files exist, are non-empty PNGs/GIFs, and optionally copy PNGs into `../porthole-website/public/images/` and check MP4/WebM/poster presence.
- **Alternative considered**: Keeping `README.md` without committed media or hosting GIFs only in `porthole-website`. Rejected because GitHub READMEs need self-contained reliable rendering via `docs/media/` without cross-site breakage.

### 4. Opt-Out PLG Export Attribution (`AppPreferences`, `MprocsConfigCodec`, `AILogExportService`, `SettingsView`)
- **Choice**:
  - Add `public var includeExportAttribution: Bool = true` to `AppPreferences` (decoded via `decodeIfPresent(... ) ?? true` to remain backward compatible with existing JSON defaults).
  - In `MprocsConfigCodec.encode(_ project: SavedProject, includeAttribution: Bool = true)`: prepend `# Generated with Porthole (https://porthole.app) — open in Porthole for 1-click Start All` above `procs:` when `includeAttribution` is true. `MprocsConfigCodec.decode` already ignores `#` comments, preserving full round-trip compatibility.
  - In `AILogExportService`: add `includeAttribution: Bool = true` to `AILogExportContext` and `AINotesExportContext`, plus optional `branch: String? = nil` on `AILogServiceMetadata` (populated by `RuntimeStore.buildAILogExportContext` via `workspaceMatch?.worktree.branch`).
  - Place `<!-- Captured via Porthole Console (<summary>) — https://porthole.app -->` (or `<!-- Captured via Porthole Console Notes — https://porthole.app -->` for Notes) on the line immediately **after** `# Porthole Log Context` / `# Porthole Console Notes`. This satisfies `app-branding` (`begins with # Porthole Log Context`) while keeping the HTML comment invisible when rendered in GitHub Issues/PRs.
  - Expose a `Toggle("Include Porthole attribution in exports", ...)` inside `SettingsView`'s `Tools & Startup` tab.
- **Alternative considered**: Putting the HTML comment above `# Porthole Log Context` (rejected—violates `app-branding` spec requirement) or making it opt-in/non-configurable (rejected—opt-out default balances organic PLG discovery with developer control).

### 5. Cross-Repo Scope Boundary (`devbar` vs `porthole-website`)
- **In this repo**: All Swift code, signing/packaging scripts, `.github/workflows/release.yml`, `packaging/homebrew/Casks/porthole.rb`, `README.md`, `LICENSE`, `docs/media/` targets, and `docs/LAUNCH_HANDOFF.md`.
- **In `porthole-website` (documented in `docs/LAUNCH_HANDOFF.md`, executed separately in that repo)**:
  - `src/data/site.ts`: update `githubUrl`, `dmgUrl`, `issuesUrl`, `releasesUrl` from `thekeldeo/dev-bar` to `thekeldeo/porthole`, and add `homebrewTapCommand` / `homebrewCaskCommand` (`brew install --cask thekeldeo/tap/porthole` staged → `brew install --cask porthole` post-notarization).
  - `src/components/Hero.astro`: add one-click copy `brew install --cask ...` pill below `Download for Mac` plus transparent Gatekeeper/build-from-source note until notarized.
  - `src/layouts/BaseLayout.astro`, `src/pages/index.astro`, `src/pages/faq.ts`, and `src/pages/guides/*.astro`: add `SoftwareApplication`, `FAQPage`, and `TechArticle` JSON-LD schemas and end-of-guide download/`brew` CTA cards.
  - `public/media/` & `public/images/`: receive `demo-v0.1.0.{mp4,webm}`, `demo-poster-v0.1.0.jpg`, and the 5 `shot-*.png` files from `encode-demo.sh` / `verify-launch-media.sh --sync-website`.

## Risks / Trade-offs

- **[Risk] Apple Developer ID enrollment or secrets are delayed past initial soft launch** → **Mitigation**: All scripts and `.github/workflows/release.yml` support staged fallback (ad-hoc + `thekeldeo/tap/porthole` + explicit `--no-quarantine` / Gatekeeper instructions in GitHub Release notes and `docs/LAUNCH_HANDOFF.md`), while activating full Hardened Runtime signing + notarization as soon as secrets are added.
- **[Risk] Large GIF file bloats git history or exceeds GitHub fast-render comfort** → **Mitigation**: `encode-demo.sh` constrains README GIF dimensions/FPS (`12 fps`, `1200px` width, 2-pass palette optimization) and warns if size exceeds 8 MB; `Hero` MP4/WebM remain outside git in `porthole-website`.
- **[Risk] Existing unit tests break if `mprocs.yaml` or `Copy for AI` output changes unexpectedly** → **Mitigation**: `MprocsConfigCodec.decode` ignores comments, `app-branding` H1 line-1 invariant is preserved, and new unit tests cover both `includeExportAttribution = true` and `false` across persistence, codec, and AI export.
- **[Risk] Demo Compose ports (`5432`, `6379`, `8088`) collide with developer's running local Postgres/Redis** → **Mitigation**: `demo-sandbox.sh` checks whether each host port is already listening (`lsof`) and shifts the host port (e.g. `15432:5432`, `16379:6379`) automatically while keeping container names/images (`postgres`, `redis`) recognizable by Porthole's `DB` tab.

## Migration Plan

1. Implement code, signing/packaging scripts, workflow, tests, `README.md`, `LICENSE`, and `docs/LAUNCH_HANDOFF.md` inside this repository (`openspec-apply-change`).
2. Run `./scripts/run-tests.sh` and `./scripts/bundle-app.sh release` + `./scripts/package-dmg.sh` to verify local build/packaging.
3. Capture the 30s demo recording and 5 Retina screenshots using `./scripts/demo-sandbox.sh start`, encode via `./scripts/encode-demo.sh`, and sync/verify via `./scripts/verify-launch-media.sh --sync-website`.
4. Rename GitHub repo `thekeldeo/dev-bar` → `thekeldeo/porthole`, create `thekeldeo/homebrew-tap` (until notarized `homebrew/homebrew-cask` PR), add Apple signing/notary secrets when ready, and execute `docs/LAUNCH_HANDOFF.md` in `porthole-website`.
