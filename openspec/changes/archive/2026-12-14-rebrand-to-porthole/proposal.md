# Proposal

## Why

The app currently ships under the working name `DevBar` with no custom macOS `.icns` app icon and a generic `network` / `server.rack` SF Symbol in the menu bar and popover. Rebranding the product to **Porthole** ("Mission control for localhost.") with the finalized Geometric Craft icon system gives it a distinctive, native macOS identity across the Dock, menu bar, console window, AI log exports, and documentation while keeping existing user preferences and notes intact.

## What Changes

- **Product naming & macOS bundle branding**: Update user-facing product naming from `DevBar` to `Porthole` (`DevBarBuildInfo.appName`, `Info.plist` `CFBundleDisplayName` and `CFBundleName`, `Porthole Console` window title, and `scripts/bundle-app.sh` bundle output path `build/Porthole.app`).
- **Custom macOS app icon**: Wire `Resources/AppIcon.icns` (Geometric Craft Option 02 squircle with slate surface, silver-white aperture ring, and glowing emerald `:` port mark) into `Resources/Info.plist` (`CFBundleIconFile`) and `scripts/bundle-app.sh` so the built app displays the custom icon in Finder, Spotlight, Dock, and `Cmd+Tab`.
- **Custom monochrome menu bar & popover icon**: Replace the generic `network` menu bar SF Symbol and `server.rack` popover header SF Symbol with a crisp monochrome Porthole aperture+colon template glyph alongside the monospaced active-port count.
- **User-facing copy, AI exports, and docs**: Update Settings descriptions and login toggle label, Process Console empty/status hints, `ProcessLogService` supervision message, `AILogExportService` Markdown headers (`# Porthole Log Context`, `# Porthole Console Notes`) and temp filename prefix (`porthole-ai-logs-`), and `README.md` (including `PORTHOLE_LOG_VIEW` env var alias alongside `DEVBAR_LOG_VIEW`).
- **Backward-compatible internal boundary**: Preserve `com.thekeldeo.devbar` bundle identifier, `UserDefaults` preference key, `Application Support/DevBar` notes directory, Swift module names (`DevBarCore`, `DevBarApp`), and `CProcSupport` C symbols so existing users keep their settings/notes and active parallel OpenSpec changes incur zero merge friction.

## Capabilities

### New Capabilities
- `app-branding`: Defines Porthole's user-facing macOS application identity — display name, custom `.icns` app icon in the app bundle, monochrome Porthole menu bar and popover glyph, Porthole Console window/copy/AI-export naming, and backward-compatible persistence/environment compatibility.

### Modified Capabilities
<!-- No existing spec requirements change; existing capabilities remain behaviorally intact under the Porthole brand. -->

## Impact

- **App bundle & packaging**: `Resources/Info.plist`, `Resources/AppIcon.icns`, `Resources/MenuBarIconTemplate.pdf` (or `.png` assets), `scripts/bundle-app.sh` (`build/Porthole.app`).
- **Swift UI & Core**: `Sources/DevBarCore/DevBarBuildInfo.swift`, `Sources/DevBarApp/DevBarApp.swift`, `Sources/DevBarApp/Views/MenuBarPopoverView.swift`, `Sources/DevBarApp/Views/SettingsView.swift`, `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift`, `Sources/DevBarApp/Views/LogViewport.swift`, `Sources/DevBarCore/Store/RuntimeStore.swift`, `Sources/DevBarCore/Logging/ProcessLogService.swift`, `Sources/DevBarCore/Tools/AILogExportService.swift`, `Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift`.
- **Tests & Docs**: `Tests/DevBarCoreTests/SmokeTests.swift`, `Tests/DevBarCoreTests/AILogExportServiceTests.swift`, `Tests/DevBarCoreTests/RuntimeStoreConsoleTests.swift`, `README.md`, `BRAND.md`.
