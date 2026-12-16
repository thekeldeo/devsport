# app-branding Specification

## Purpose

Defines Devsport's user-facing macOS application identity — display name, custom macOS app icon bundle packaging, monochrome menu bar and popover mark, console/settings/AI-export naming, and backward-compatible storage and environment behavior.

## Requirements

### Requirement: Package macOS application bundle as Devsport with custom app icon
The system SHALL package its macOS application bundle under the display name `Devsport` (`Devsport.app`) with `CFBundleDisplayName` and `CFBundleName` set to `Devsport`, `CFBundleIconFile` referencing `AppIcon`, and `AppIcon.icns` included inside `Contents/Resources/` so Finder, Spotlight, the Dock, and `Cmd+Tab` render the Devsport Geometric Craft app icon.

#### Scenario: Building the macOS app bundle produces Devsport.app with icon metadata
- **WHEN** a developer runs `./scripts/bundle-app.sh`
- **THEN** the script produces `build/Devsport.app` whose `Contents/Info.plist` sets `CFBundleDisplayName` and `CFBundleName` to `Devsport` and `CFBundleIconFile` to `AppIcon`, and whose `Contents/Resources/AppIcon.icns` exists and is readable

#### Scenario: Launching Devsport displays the Devsport Console window title
- **WHEN** the user opens the primary console window
- **THEN** the window title reads `Devsport Console` and the build metadata reports `Devsport` as the application display name

### Requirement: Render monochrome Devsport glyph in the menu bar and popover header
The system SHALL display the monochrome Devsport aperture-and-colon template glyph in the macOS menu bar item alongside the monospaced active-port count (when one or more dev ports are active), and use the Devsport glyph beside the `Devsport` title in the menu bar popover header, adapting automatically to light and dark menu bar appearances.

#### Scenario: Viewing the menu bar status item with active local dev ports
- **WHEN** one or more developer ports are active
- **THEN** the macOS menu bar renders the Devsport template glyph paired with the active port count in monospaced digits rather than a generic network symbol

#### Scenario: Opening the menu bar popover header
- **WHEN** the user clicks the menu bar item to open the popover
- **THEN** the popover header displays the Devsport mark beside the `Devsport` title

### Requirement: Use Devsport naming across user-facing copy, AI exports, and documentation
The system SHALL use `Devsport` consistently across Settings copy (workspace description and launch-at-login toggle), Console supervision hints, AI log and notes export Markdown headers (`# Devsport Log Context` and `# Devsport Console Notes`) and temp export filenames (`devsport-ai-logs-*.md`), and project documentation (`README.md`).

#### Scenario: Copying log context or console notes for an AI agent
- **WHEN** the user exports log context or console notes using the AI handoff actions
- **THEN** the generated Markdown begins with `# Devsport Log Context` or `# Devsport Console Notes` respectively and any temporary export file uses the `devsport-ai-logs-` prefix

#### Scenario: Viewing Settings and empty supervision states
- **WHEN** the user opens Settings or views an unsupervised process hint in the Console
- **THEN** all user-visible sentences refer to `Devsport` rather than `DevBar`

### Requirement: Preserve backward compatibility for persisted user data and environment flags
The system SHALL preserve existing persisted user preferences, saved projects, console notes, and bundle-identifier continuity across the rebrand, and SHALL accept `DEVSPORT_LOG_VIEW`, legacy `PORTHOLE_LOG_VIEW`, and legacy `DEVBAR_LOG_VIEW` for log-view mode selection (with `DEVSPORT_LOG_VIEW` taking precedence, followed by `PORTHOLE_LOG_VIEW`, and then `DEVBAR_LOG_VIEW`).

#### Scenario: Upgrading from a previous DevBar or Porthole build preserves preferences and notes
- **WHEN** a user launches `Devsport.app` on a machine with existing `DevBar` or `Porthole` preferences, saved projects, or console notes
- **THEN** the app continues loading the existing preferences (`com.thekeldeo.devbar.preferences.v1`), notes directory (`Application Support/DevBar`), and bundle identifier (`com.thekeldeo.devbar`) without requiring manual migration

#### Scenario: Launching with DEVSPORT_LOG_VIEW, PORTHOLE_LOG_VIEW, or DEVBAR_LOG_VIEW
- **WHEN** the app is launched with `DEVSPORT_LOG_VIEW=swift`, legacy `PORTHOLE_LOG_VIEW=swift`, or legacy `DEVBAR_LOG_VIEW=swift`
- **THEN** the console respects the selected log view mode, preferring `DEVSPORT_LOG_VIEW`, then `PORTHOLE_LOG_VIEW`, and then `DEVBAR_LOG_VIEW` if multiple environment variables are present

### Requirement: Align repository URLs, category positioning, README launch media, and license
The system SHALL use `https://github.com/thekeldeo/porthole` and `https://porthole.app` across documentation and packaging links, position the project as `"Porthole — Localhost Port & Log Console for macOS"`, include badges, top launch media (`docs/media/`), Homebrew and DMG installation instructions (with transparent Gatekeeper guidance for unnotarized builds), and ship a `LICENSE` file in the repository root.

#### Scenario: Inspecting README.md for launch positioning and installation
- **WHEN** a developer visits the repository `README.md`
- **THEN** the header presents `"Porthole — Localhost Port & Log Console for macOS"`, status badges (macOS 14+, Swift 6, License, Release/Homebrew), a top demo preview from `docs/media/`, Homebrew Cask and DMG install instructions, and zero remaining `thekeldeo/dev-bar` links

#### Scenario: Checking repository license metadata
- **WHEN** a developer inspects the repository root for open-source licensing
- **THEN** a `LICENSE` file is present and matches the license declared in `README.md` badges

### Requirement: Declare AppleEvents usage description for Terminal automation under Hardened Runtime
`Resources/Info.plist` SHALL include a user-facing `NSAppleEventsUsageDescription` explaining why Porthole automates supported terminal applications (`Terminal`, `iTerm2`) when launching `Open in Terminal` or AI CLI log sessions under Hardened Runtime.

#### Scenario: Inspecting bundled Info.plist for AppleEvents permission metadata
- **WHEN** `build/Porthole.app` is packaged via `./scripts/bundle-app.sh`
- **THEN** `build/Porthole.app/Contents/Info.plist` contains a non-empty `NSAppleEventsUsageDescription` referencing Porthole alongside preserved `CFBundleIdentifier` (`com.thekeldeo.devbar`)
