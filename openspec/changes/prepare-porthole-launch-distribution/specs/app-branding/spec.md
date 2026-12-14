# Spec Delta

## ADDED Requirements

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
