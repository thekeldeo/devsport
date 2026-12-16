# release-signing-and-distribution Specification

## Purpose

Defines reproducible macOS application bundle signing, notarization, GitHub Release artifact generation, and Homebrew Cask packaging so Porthole installs cleanly without Gatekeeper warnings on macOS Sonoma and Sequoia or falls back transparently when signing credentials are absent.

## Requirements

### Requirement: Sign macOS app bundle with Developer ID and Hardened Runtime when credentials are configured
The release bundling script SHALL sign `build/Porthole.app` with an Apple Developer ID Application identity, Hardened Runtime, timestamp, and AppleEvents entitlement when signing credentials are provided, and SHALL fall back to ad-hoc signing with explicit status output when no Developer ID identity is available.

#### Scenario: Developer ID signing environment is configured
- **WHEN** the bundling workflow runs with an available Developer ID Application signing identity
- **THEN** `build/Porthole.app` is signed with Hardened Runtime, timestamp, and the app entitlements file, and `codesign --verify --deep --strict` succeeds

#### Scenario: Staged local or unsigned CI build lacks Developer ID identity
- **WHEN** the bundling workflow runs without Developer ID signing credentials
- **THEN** the script produces an ad-hoc signed `build/Porthole.app` and clearly reports that the build is ad-hoc signed and unnotarized

### Requirement: Package, sign, notarize, and staple DMG release artifacts with staged fallback
The DMG packaging script SHALL produce `build/Porthole-v<version>.dmg` and `build/Porthole.dmg` alongside SHA-256 checksums, and when Developer ID and notarization credentials are configured it SHALL sign the DMG, submit it for Apple notarization, staple the notarization ticket, and verify Gatekeeper assessment (`spctl --assess`).

#### Scenario: Full Developer ID signing and notarization pass
- **WHEN** DMG packaging runs with Developer ID signing and `notarytool` credentials configured
- **THEN** the produced DMGs are signed, accepted by Apple notarization, stapled, and printed with their exact SHA-256 digests

#### Scenario: Staged pre-notarization DMG packaging
- **WHEN** DMG packaging runs without notarization credentials
- **THEN** the script produces `Porthole-v<version>.dmg`, `Porthole.dmg`, and the SHA-256 digest while emitting a clear warning that notarization was skipped

### Requirement: Automate release validation and artifact publishing in GitHub Actions
The repository SHALL include a GitHub Actions release workflow triggered on version tags (`v*`) or manual dispatch that runs the test suite, builds and packages the DMG artifacts, signs and notarizes when repository secrets are configured, uploads release artifacts with SHA-256 checksums, and updates the custom Homebrew tap cask when tap credentials are present.

#### Scenario: Tagged release with signing and tap secrets configured
- **WHEN** a `v*` tag is pushed with Apple signing, notarization, and custom Homebrew tap secrets configured
- **THEN** the workflow runs tests, produces a signed and notarized DMG, attaches `Porthole-v<version>.dmg`, `Porthole.dmg`, and checksums to the GitHub Release, and updates `Casks/porthole.rb` in the custom tap

#### Scenario: Tagged release without Apple notarization secrets yet
- **WHEN** a `v*` tag is pushed before Apple Developer ID secrets are configured
- **THEN** the workflow still runs tests, builds `Porthole-v<version>.dmg` and `Porthole.dmg`, publishes them with SHA-256 checksums, and includes explicit Gatekeeper fallback instructions in the release notes

### Requirement: Provide aligned Homebrew Cask definition for custom tap and official cask readiness
The repository SHALL maintain `packaging/homebrew/Casks/porthole.rb` pointing to `https://github.com/thekeldeo/porthole`, matching the release DMG asset URL, macOS Sonoma+ dependency, and cleanup `zap` paths (`Application Support/DevBar`, `Application Support/Porthole`, and `com.thekeldeo.devbar.plist`).

#### Scenario: Inspecting or installing from the cask formula
- **WHEN** a user installs `porthole` via the custom Homebrew tap (`thekeldeo/tap/porthole`) or official cask after notarization
- **THEN** Homebrew downloads `Porthole-v<version>.dmg` from `https://github.com/thekeldeo/porthole`, installs `Porthole.app`, and cleans up persisted DevBar/Porthole preferences and support directories on `brew uninstall --zap`
