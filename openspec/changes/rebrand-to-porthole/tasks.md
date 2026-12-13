# Tasks

## 1. Core Identity & Backward-Compatible Environment Support

- [x] 1.1 Update `DevBarBuildInfo.appName` to `"Porthole"` (keeping `bundleIdentifier = "com.thekeldeo.devbar"`) and add a `logViewMode(environment:)` helper that reads `PORTHOLE_LOG_VIEW` with fallback to `DEVBAR_LOG_VIEW` in `Sources/DevBarCore/DevBarBuildInfo.swift`; update `Tests/DevBarCoreTests/SmokeTests.swift` to assert `DevBarBuildInfo.appName == "Porthole"`, `bundleIdentifier == "com.thekeldeo.devbar"`, and `PORTHOLE_LOG_VIEW` / `DEVBAR_LOG_VIEW` precedence, then verify with `swift test --filter SmokeTests`.
- [x] 1.2 Wire the `PORTHOLE_LOG_VIEW` / `DEVBAR_LOG_VIEW` helper into `Sources/DevBarCore/Store/RuntimeStore.swift` and `Sources/DevBarApp/Views/LogViewport.swift`, and add `"porthole"` and `"portholeapp"` alongside `"devbarapp"` in `Sources/DevBarCore/Runtime/ProcessTreeAndClassifier.swift`; verify with `swift test --filter ProcessTreeAndClassifierTests`.

## 2. App Bundle Metadata & Icon Packaging

- [x] 2.1 Update `Resources/Info.plist` to set `CFBundleName` and `CFBundleDisplayName` to `Porthole` and add `<key>CFBundleIconFile</key><string>AppIcon</string>` (keeping `CFBundleExecutable` as `DevBarApp` and `CFBundleIdentifier` as `com.thekeldeo.devbar`), and verify valid plist syntax with `plutil -lint Resources/Info.plist`.
- [x] 2.2 Update `scripts/bundle-app.sh` to output `build/Porthole.app` and copy `Resources/AppIcon.icns`, `Resources/MenuBarIconTemplate.png`, and `Resources/MenuBarIconTemplate@2x.png` into `$APP_DIR/Contents/Resources/`; verify by running `./scripts/bundle-app.sh` and checking `build/Porthole.app/Contents/Resources/AppIcon.icns` and `plutil -p build/Porthole.app/Contents/Info.plist`.

## 3. Menu Bar Glyph, Popover Mark & User-Facing UI Copy

- [x] 3.1 Create `Sources/DevBarApp/Views/PortholeMark.swift` providing (a) an `18×18` template `NSImage` loader (`MenuBarIconTemplate` from `Bundle.main` with a crisp programmatic ring+colon vector fallback for unbundled runs) and (b) a reusable SwiftUI `PortholeMark` view for the popover header; update `Sources/DevBarApp/DevBarApp.swift` to rename the console window to `"Porthole Console"` and render the Porthole template image in `MenuBarExtra`, and update `Sources/DevBarApp/Views/MenuBarPopoverView.swift` to replace `server.rack` with `PortholeMark`; verify with `swift build`.
- [x] 3.2 Update user-facing `"DevBar"` strings to `"Porthole"` in `Sources/DevBarApp/Views/SettingsView.swift`, `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift`, and `Sources/DevBarCore/Logging/ProcessLogService.swift`; verify with `grep -rn "DevBar" Sources/DevBarApp/Views/ Sources/DevBarCore/Logging/ProcessLogService.swift` that no user-visible `DevBar` strings remain.

## 4. AI Export Branding & Documentation

- [x] 4.1 Update `Sources/DevBarCore/Tools/AILogExportService.swift` to emit `# Porthole Log Context`, `# Porthole Console Notes`, and `porthole-ai-logs-\(UUID().uuidString).md`, and update matching assertions in `Tests/DevBarCoreTests/AILogExportServiceTests.swift` and `Tests/DevBarCoreTests/RuntimeStoreConsoleTests.swift`; verify with `swift test --filter "AILogExportServiceTests|RuntimeStoreConsoleTests"`.
- [x] 4.2 Update `README.md` to rebrand headings, feature copy, `PORTHOLE_LOG_VIEW=paged` docs, and `open build/Porthole.app` launch command to Porthole (linking `BRAND.md` for brand guidelines); verify no stale `DevBar` product references remain in `README.md`.

## 5. End-to-End Verification

- [x] 5.1 Run the full test suite (`./scripts/run-tests.sh`) and macOS app bundle build (`./scripts/bundle-app.sh`) and verify all tests pass and `build/Porthole.app` packages cleanly with the Porthole icon and plist metadata.

## Workflow follow-up

- Run `openspec-verify-change` on `rebrand-to-porthole` after implementation completes.
- Archive the change once verified.
