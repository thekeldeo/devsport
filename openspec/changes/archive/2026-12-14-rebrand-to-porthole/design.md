# Design

## Context

See `proposal.md` for motivation and scope.

Current codebase findings:
- `Resources/Info.plist` sets `CFBundleName` and `CFBundleDisplayName` to `DevBar`, `CFBundleIdentifier` to `com.thekeldeo.devbar`, `CFBundleExecutable` to `DevBarApp`, and has no `CFBundleIconFile`.
- `scripts/bundle-app.sh` copies only `DevBarApp` and `Info.plist` into `build/DevBar.app` and does not populate `Contents/Resources/` with icon assets.
- `Sources/DevBarCore/DevBarBuildInfo.swift` centralizes `appName = "DevBar"` and `bundleIdentifier = "com.thekeldeo.devbar"`.
- `Sources/DevBarApp/DevBarApp.swift` uses `Window("DevBar Console", id: "console")` and `Image(systemName: "network")` in `MenuBarExtra`.
- `Sources/DevBarApp/Views/MenuBarPopoverView.swift` renders `Image(systemName: "server.rack")` beside `Text(DevBarBuildInfo.appName)`.
- User-facing `DevBar` strings appear in `SettingsView.swift`, `ProcessConsoleWindowView.swift`, `ProcessLogService.swift`, `AILogExportService.swift`, and `README.md`.
- `LogViewport.swift` and `RuntimeStore.swift` read `DEVBAR_LOG_VIEW`.
- `PreferencesStore.swift` (`com.thekeldeo.devbar.preferences.v1`), `LogNotesStore.swift` (`Application Support/DevBar`), and `SMAppService`/login-item registration rely on the existing bundle identifier and storage paths.
- Six active in-flight OpenSpec changes modify files under `Sources/DevBarApp` and `Sources/DevBarCore`.

Production brand assets (`Resources/AppIcon.icns`, `Resources/AppIcon-1024.png`, `Resources/MenuBarIconTemplate.png`, `Resources/MenuBarIconTemplate@2x.png`, `Resources/MenuBarIconTemplate.svg`, and `BRAND.md`) have already been generated and verified per Option 02 (Geometric Craft).

## Goals / Non-Goals

**Goals:**
- Deliver a complete user-facing rebrand to **Porthole** across app bundle (`build/Porthole.app`), macOS Dock/Spotlight/Finder icon (`AppIcon.icns`), menu bar glyph, popover header, Console window title, Settings, supervision messages, AI exports, and `README.md`.
- Ensure the Porthole menu bar glyph renders crisply in both bundled (`Porthole.app`) and unbundled (`swift run`) executions and adapts automatically to light/dark menu bars.
- Preserve existing user preferences, saved projects, console notes, and login-item registration without data loss.
- Keep diffs surgical so in-flight OpenSpec changes do not hit directory or module rename conflicts.

**Non-Goals:**
- Renaming SwiftPM targets/modules (`DevBarCore`, `DevBarApp`, `DevBarCoreTests`), source directory paths, or `CProcSupport` C function prefixes (`devbar_*`).
- Changing `CFBundleIdentifier` (`com.thekeldeo.devbar`), `UserDefaults` preference keys, or `Application Support/DevBar` storage directories in this change.
- Renaming existing `DevBarBuildInfo` or `DevBarFeatureFlags` Swift type names.

## Decisions

### 1. Product-layer rebrand while keeping internal Swift module & storage identifiers stable
- **Decision**: Rename all user-visible identifiers (`Porthole.app`, `CFBundleDisplayName`/`CFBundleName`, `DevBarBuildInfo.appName`, window titles, UI strings, AI export headers, `README.md`), while retaining `com.thekeldeo.devbar`, `DevBarCore`/`DevBarApp` Swift targets, `PreferencesStore.defaultUserDefaultsKey`, and `Application Support/DevBar`.
- **Rationale**: Changing `CFBundleIdentifier` or storage keys would reset existing users' saved projects, watched folders, notes, and login-item permissions; renaming Swift targets would conflict with 6 active OpenSpec changes in this repo.
- **Alternative considered**: Full codebase rename (`Sources/PortholeCore`, `com.thekeldeo.porthole` + one-time data migrator). Deferred to a future dedicated refactor once in-flight changes are archived.

### 2. Custom `AppIcon.icns` copied into `Contents/Resources/` by `bundle-app.sh`
- **Decision**: Add `<key>CFBundleIconFile</key><string>AppIcon</string>` to `Resources/Info.plist`, and update `scripts/bundle-app.sh` to build `build/Porthole.app` and copy `Resources/AppIcon.icns` plus `Resources/MenuBarIconTemplate*.png` into `$APP_DIR/Contents/Resources/`.
- **Rationale**: The project uses SwiftPM + `scripts/bundle-app.sh` rather than an `.xcodeproj` Asset Catalog build phase. Copying `AppIcon.icns` directly into `Contents/Resources/` with `CFBundleIconFile` is standard, deterministic, and requires no `actool` dependency.
- **Alternative considered**: Adding an `.xcassets` bundle and invoking `actool` in `bundle-app.sh`. Rejected because Xcode full toolchain may not be required when building via Swift CLT (`Package.swift` explicitly supports CommandLineTools).

### 3. Vector SwiftUI `PortholeMark` + bundled template PNG for menu bar & popover
- **Decision**: Add a lightweight reusable `PortholeMark` view in `Sources/DevBarApp/Views/PortholeMark.swift` (and load `MenuBarIconTemplate` as an `NSImage` with `isTemplate = true` in `MenuBarExtra`, falling back to rendering the exact same ring+colon vector into an `18×18` template `NSImage` when unbundled). Use the same `PortholeMark` in `MenuBarPopoverView` header instead of `server.rack`.
- **Rationale**: SwiftUI `MenuBarExtra` renders `NSImage(isTemplate: true)` with pixel-crisp macOS menu bar vibrancy in both light and dark modes (including translucent wallpaper tinting), and the programmatic CoreGraphics/AppKit template fallback guarantees identical rendering during `swift run` when `Bundle.main` is not an `.app` bundle.
- **Alternative considered**: Pure SwiftUI `Canvas` directly inside `MenuBarExtra` label. SwiftUI `MenuBarExtra` labels historically flatten/clip custom `Shape`/`Canvas` rendering inconsistently compared to a template `NSImage`.

### 4. Dual environment variable lookup (`PORTHOLE_LOG_VIEW` with `DEVBAR_LOG_VIEW` fallback)
- **Decision**: Extract a tiny helper (e.g. on `DevBarBuildInfo` or `LogViewport`) that reads `PORTHOLE_LOG_VIEW` first and falls back to `DEVBAR_LOG_VIEW`, used consistently in both `LogViewport.swift` and `RuntimeStore.swift`.
- **Rationale**: Lets documentation and users adopt `PORTHOLE_LOG_VIEW` immediately without breaking existing scripts or benchmarks using `DEVBAR_LOG_VIEW`.

### 5. Process classifier boundary list compatibility
- **Decision**: Add `"porthole"` and `"portholeapp"` alongside `"devbarapp"` in `ProcessTreeAndClassifier.swift`'s boundary executable set.
- **Rationale**: Keeps launcher-boundary classification resilient whether the executable is `DevBarApp` inside `Porthole.app` or a future renamed binary.

## Risks / Trade-offs

- **[Risk] macOS Finder / Dock icon cache showing stale generic icon after rebuilding `Porthole.app`** → Mitigation: Creating a fresh bundle path `build/Porthole.app` (instead of overwriting `build/DevBar.app`) avoids LaunchServices icon cache collisions; `bundle-app.sh` also removes any previous `build/Porthole.app` cleanly before recreating and ad-hoc signing it.
- **[Risk] Existing tests asserting `"DevBar"`, `"# DevBar Log Context"`, or `"# DevBar Console Notes"`** → Mitigation: Update `SmokeTests.swift`, `AILogExportServiceTests.swift`, and `RuntimeStoreConsoleTests.swift` explicitly in the task list and verify with `./scripts/run-tests.sh`.
- **[Risk] Hardcoded `build/DevBar.app` references in scripts or README** → Mitigation: Audit `scripts/` and `README.md`; note `scripts/console-benchmark.py` targets `.build/release/DevBarApp` (the SwiftPM executable product name, which stays `DevBarApp`), so benchmarks keep working unchanged.
