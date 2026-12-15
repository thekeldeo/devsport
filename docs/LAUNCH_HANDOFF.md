# Devsport Launch Handoff & Cross-Repo Checklist

This document defines the exact scope boundary between this repository (`devbar` / `thekeldeo/devsport`) and external launch targets (`../devsport-website`, GitHub repository administration, Apple Developer ID notarization, and Homebrew Cask taps).

> **Scope invariant:** All code, packaging scripts, workflows, and docs in this change live strictly inside this repository. Apply the `devsport-website` and external infrastructure steps below directly in their respective repositories/consoles.

---

## 1. Local Media Capture & Sync Workflow

Run these commands from the root of this repository after building `build/Devsport.app`:

```bash
# 1. Start deterministic demo servers (main :5173, feat/billing :5174, api :8080) + Docker Compose (if running)
./scripts/demo-sandbox.sh start

# 2. Launch Devsport and capture:
#    - 1 raw screen recording (~30s) of the menu bar → Console → AI export flow
#    - 5 Retina PNG screenshots saved to docs/media/:
#      * docs/media/shot-menubar-worktrees.png
#      * docs/media/shot-databases-tab.png
#      * docs/media/shot-console-live-logs.png
#      * docs/media/shot-notes-ai-export.png
#      * docs/media/shot-saved-projects-docker.png
open build/Devsport.app

# 3. Encode MP4, WebM, JPG poster (into ../devsport-website/public/media) + README GIF (into docs/media/)
./scripts/encode-demo.sh /path/to/raw-recording.mov 0.1.0

# 4. Verify all assets in docs/media/ and sync the 5 PNGs into ../devsport-website/public/images/
./scripts/verify-launch-media.sh --sync-website

# 5. Stop the demo sandbox when finished
./scripts/demo-sandbox.sh stop
```

---

## 2. `devsport-website` Handoff Checklist (`../devsport-website`)

### 2.1 Update repository URLs & Homebrew commands (`src/data/site.ts`)

Replace `thekeldeo/dev-bar` with `thekeldeo/devsport` and expose Homebrew commands:

```ts
export const siteConfig = {
  name: 'Devsport',
  siteUrl: 'https://devsport.app',
  version: 'v0.1.0',
  releaseDate: 'December 2026',
  macosRequirement: 'macOS 14+',
  appSize: '4.3 MB',
  githubUrl: 'https://github.com/thekeldeo/devsport',
  dmgUrl: 'https://github.com/thekeldeo/devsport/releases/latest/download/Devsport.dmg',
  issuesUrl: 'https://github.com/thekeldeo/devsport/issues',
  releasesUrl: 'https://github.com/thekeldeo/devsport/releases',
  homebrewTapCommand: 'brew install --cask thekeldeo/tap/devsport',
  homebrewCaskCommand: 'brew install --cask devsport',
  // ...
} as const;
```

### 2.2 Add copyable Homebrew install pill + Gatekeeper fallback (`src/components/Hero.astro`)

Below `#hero-download-cta` (`Download for Mac`):
1. Add a one-click copy pill displaying `siteConfig.homebrewTapCommand` (`brew install --cask thekeldeo/tap/devsport` during custom tap phase; switch to `siteConfig.homebrewCaskCommand` after `homebrew/homebrew-cask` acceptance).
2. Add a concise, transparent pre-notarization fallback note until Apple Developer ID notarization is live:
   - Mention `xattr -dr com.apple.quarantine /Applications/Devsport.app` (or **System Settings → Privacy & Security → Open Anyway**), or building from source via `./scripts/bundle-app.sh`.
3. Update `src/data/faq.ts` ("How do I open Devsport if macOS Gatekeeper warns on first launch?" and "How do I uninstall Devsport?") once notarized or to include `brew uninstall --zap devsport`.

### 2.3 Add JSON-LD structured data (`BaseLayout.astro`, `index.astro`, `faq.ts`, `guides/*.astro`)

- **`src/layouts/BaseLayout.astro`**: Add an optional `structuredData?: Record<string, unknown> | Record<string, unknown>[]` prop in `Props` and render `<script type="application/ld+json" set:html={JSON.stringify(item)} />` inside `<head>`.
- **`src/pages/index.astro`**: Pass `SoftwareApplication` (`operatingSystem: "macOS 14+"`, `applicationCategory: "DeveloperApplication"`, `offers.price: "0"`, `downloadUrl: siteConfig.dmgUrl`) and `FAQPage` (mapped from `faqItems` in `src/data/faq.ts`).
- **Guide pages**: Pass `TechArticle` JSON-LD (`headline`, `description`, `url`, `publisher`, `about: "Devsport"`) on each guide page.

### 2.4 Add bottom download / Homebrew CTAs on all 3 guides

Add a shared bottom CTA card (direct DMG download + `brew install --cask thekeldeo/tap/devsport` copy command + link back to `/`) at the end of:
- `src/pages/guides/ai-agent-log-context.astro`
- `src/pages/guides/find-process-on-port-mac.astro`
- `src/pages/guides/git-worktree-local-servers.astro`

### 2.5 Website media targets (`public/media/` & `public/images/`)

Confirm the following files exist and render cleanly in `../devsport-website` before deploying:
- `public/media/demo-v0.1.0.mp4`
- `public/media/demo-v0.1.0.webm`
- `public/media/demo-poster-v0.1.0.jpg`
- `public/images/shot-menubar-worktrees.png`
- `public/images/shot-databases-tab.png`
- `public/images/shot-console-live-logs.png`
- `public/images/shot-notes-ai-export.png`
- `public/images/shot-saved-projects-docker.png`

---

## 3. External GitHub, Apple Developer ID, & Homebrew Infrastructure

### 3.1 Rename GitHub repository (`thekeldeo/dev-bar` → `thekeldeo/devsport`)

1. In GitHub **Settings → General → Repository name**, rename `dev-bar` to `devsport` (GitHub keeps redirects from `thekeldeo/dev-bar`, while new links in `README.md`, `packaging/homebrew/Casks/devsport.rb`, and `devsport-website` point to `https://github.com/thekeldeo/devsport`).
2. Set repository website to `https://devsport.app`, description to `Localhost Port & Log Console for macOS`, and topics (`macos`, `swift`, `swiftui`, `localhost`, `developer-tools`, `menubar-app`, `claude-code`, `git-worktree`, `docker`, `mprocs`, `logs`).
3. Update local git remotes if needed:
   ```bash
   git remote set-url origin https://github.com/thekeldeo/devsport.git
   ```

### 3.2 Configure GitHub Actions signing & notarization secrets (`.github/workflows/release.yml`)

The workflow builds and publishes staged ad-hoc DMGs immediately, and automatically enables Hardened Runtime signing, Apple notarization, stapling, and custom tap publishing once these repository secrets are added:

| Secret | Required for | Notes |
| --- | --- | --- |
| `APPLE_CERTIFICATE_P12_BASE64` | Developer ID signing | Base64-encoded `.p12` containing `Developer ID Application` cert + private key |
| `APPLE_CERTIFICATE_PASSWORD` | Developer ID signing | Export password for the `.p12` |
| `APPLE_DEVELOPER_IDENTITY` | Optional override | e.g. `Developer ID Application: Your Name (TEAMID)`; auto-detected from `.p12` if omitted |
| `APPLE_NOTARY_KEY_ID` | Apple notarization | App Store Connect API Key ID |
| `APPLE_NOTARY_ISSUER_ID` | Apple notarization | App Store Connect Issuer UUID |
| `APPLE_NOTARY_PRIVATE_KEY` | Apple notarization | Contents (or base64) of `AuthKey_<KEY_ID>.p8` |
| `HOMEBREW_TAP_TOKEN` | Custom tap auto-PR/push | Fine-grained PAT with `contents: write` on `thekeldeo/homebrew-tap` |

### 3.3 Interim custom Homebrew tap (`thekeldeo/homebrew-tap`)

1. Create repository `https://github.com/thekeldeo/homebrew-tap`.
2. Copy `packaging/homebrew/Casks/devsport.rb` into `Casks/devsport.rb` (with exact release `sha256` from `build/SHA256SUMS.txt`).
3. Once `HOMEBREW_TAP_TOKEN` is set, pushing any `v*` tag triggers `.github/workflows/release.yml` to update `Casks/devsport.rb` automatically.
4. Users install with:
   ```bash
   brew install --cask thekeldeo/tap/devsport
   ```

### 3.4 Graduating to official `Homebrew/homebrew-cask`

Once all criteria are met:
1. Active Developer ID signing + Apple notarization/stapling verified (`spctl -a -t open --context context:primary-signature -v build/Devsport-v<version>.dmg`).
2. Repository meets `homebrew-cask` notability requirements (public GitHub repo with ~75+ stars / active releases).
3. Remove the temporary `caveats <<~EOS ... EOS` block from `packaging/homebrew/Casks/devsport.rb` and submit a PR adding `Casks/d/devsport.rb` to `Homebrew/homebrew-cask`, then switch README and `devsport-website` install commands to `brew install --cask devsport`.
