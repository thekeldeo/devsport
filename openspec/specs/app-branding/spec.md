# app-branding Specification

## Purpose

Defines Porthole's user-facing macOS application identity — display name, custom macOS app icon bundle packaging, monochrome menu bar and popover mark, console/settings/AI-export naming, and backward-compatible storage and environment behavior.

## Requirements

### Requirement: Package macOS application bundle as Porthole with custom app icon
The system SHALL package its macOS application bundle under the display name `Porthole` (`Porthole.app`) with `CFBundleDisplayName` and `CFBundleName` set to `Porthole`, `CFBundleIconFile` referencing `AppIcon`, and `AppIcon.icns` included inside `Contents/Resources/` so Finder, Spotlight, the Dock, and `Cmd+Tab` render the Porthole Geometric Craft app icon.

#### Scenario: Building the macOS app bundle produces Porthole.app with icon metadata
- **WHEN** a developer runs `./scripts/bundle-app.sh`
- **THEN** the script produces `build/Porthole.app` whose `Contents/Info.plist` sets `CFBundleDisplayName` and `CFBundleName` to `Porthole` and `CFBundleIconFile` to `AppIcon`, and whose `Contents/Resources/AppIcon.icns` exists and is readable

#### Scenario: Launching Porthole displays the Porthole Console window title
- **WHEN** the user opens the primary console window
- **THEN** the window title reads `Porthole Console` and the build metadata reports `Porthole` as the application display name

### Requirement: Render monochrome Porthole glyph in the menu bar and popover header
The system SHALL display the monochrome Porthole aperture-and-colon template glyph in the macOS menu bar item alongside the monospaced active-port count (when one or more dev ports are active), and use the Porthole glyph beside the `Porthole` title in the menu bar popover header, adapting automatically to light and dark menu bar appearances.

#### Scenario: Viewing the menu bar status item with active local dev ports
- **WHEN** one or more developer ports are active
- **THEN** the macOS menu bar renders the Porthole template glyph paired with the active port count in monospaced digits rather than a generic network symbol

#### Scenario: Opening the menu bar popover header
- **WHEN** the user clicks the menu bar item to open the popover
- **THEN** the popover header displays the Porthole mark beside the `Porthole` title

### Requirement: Use Porthole naming across user-facing copy, AI exports, and documentation
The system SHALL use `Porthole` consistently across Settings copy (workspace description and launch-at-login toggle), Console supervision hints, AI log and notes export Markdown headers (`# Porthole Log Context` and `# Porthole Console Notes`) and temp export filenames (`porthole-ai-logs-*.md`), and project documentation (`README.md`).

#### Scenario: Copying log context or console notes for an AI agent
- **WHEN** the user exports log context or console notes using the AI handoff actions
- **THEN** the generated Markdown begins with `# Porthole Log Context` or `# Porthole Console Notes` respectively and any temporary export file uses the `porthole-ai-logs-` prefix

#### Scenario: Viewing Settings and empty supervision states
- **WHEN** the user opens Settings or views an unsupervised process hint in the Console
- **THEN** all user-visible sentences refer to `Porthole` rather than `DevBar`

### Requirement: Preserve backward compatibility for persisted user data and environment flags
The system SHALL preserve existing persisted user preferences, saved projects, console notes, and bundle-identifier continuity across the rebrand, and SHALL accept both `PORTHOLE_LOG_VIEW` and legacy `DEVBAR_LOG_VIEW` for log-view mode selection (with `PORTHOLE_LOG_VIEW` taking precedence when both are set).

#### Scenario: Upgrading from a previous DevBar build preserves preferences and notes
- **WHEN** a user launches `Porthole.app` on a machine with existing `DevBar` preferences, saved projects, or console notes
- **THEN** the app continues loading the existing preferences (`com.thekeldeo.devbar.preferences.v1`), notes directory (`Application Support/DevBar`), and bundle identifier (`com.thekeldeo.devbar`) without requiring manual migration

#### Scenario: Launching with either PORTHOLE_LOG_VIEW or DEVBAR_LOG_VIEW
- **WHEN** the app is launched with `PORTHOLE_LOG_VIEW=swift` or legacy `DEVBAR_LOG_VIEW=swift`
- **THEN** the console respects the selected log view mode, preferring `PORTHOLE_LOG_VIEW` if both environment variables are present
