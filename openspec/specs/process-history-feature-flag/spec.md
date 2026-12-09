# process-history-feature-flag Specification

## Purpose

Gates Process History recording and stopped-history UI behind a feature flag (`isProcessHistoryEnabled`, defaulting to `false`) so the app focuses on live active ports until history is ready to be enabled in a future release.

## Requirements

### Requirement: Process History feature flag defaults to disabled
The system SHALL define a `DevBarFeatureFlags` configuration whose `isProcessHistoryEnabled` flag defaults to `false` and can be injected into `RuntimeStore` for testing or future release enablement.

#### Scenario: Default RuntimeStore initializes with history disabled
- **WHEN** `RuntimeStore` is initialized with default feature flags
- **THEN** `isProcessHistoryEnabled` is `false`

### Requirement: History recording is skipped when disabled
When `isProcessHistoryEnabled` is `false`, `RuntimeStore` SHALL NOT record new or updated `PortHistoryItem` entries during polling or port refreshes, and SHALL leave any previously persisted `portHistory` entries untouched.

#### Scenario: Polling does not mutate port history when disabled
- **WHEN** a refresh discovers active listening ports while `isProcessHistoryEnabled` is `false`
- **THEN** `preferences.portHistory` is not modified or persisted

### Requirement: History UI controls are hidden when disabled
When `isProcessHistoryEnabled` is `false`, the Menu Bar Popover SHALL NOT render stopped `PortHistoryItem` rows, SHALL hide the `Running only` filter chip and `Clear Stopped` action, and SHALL label the live port section `Active Ports` instead of `History`.

#### Scenario: Popover omits stopped history and history-only controls when disabled
- **WHEN** `isProcessHistoryEnabled` is `false` and previously recorded stopped history entries exist in preferences
- **THEN** the Popover renders only live running ports under the `Active Ports` header and hides `Running only` and `Clear Stopped`

### Requirement: Enabling the feature flag restores history behavior
When `isProcessHistoryEnabled` is `true`, `RuntimeStore` and the Menu Bar Popover SHALL record discovered non-system-noise ports to history, display stopped history rows within the matching tab, and expose the `Running only` and `Clear Stopped` controls.

#### Scenario: History recording and stopped rows work when flag is enabled
- **WHEN** `RuntimeStore` is initialized with `isProcessHistoryEnabled = true`
- **THEN** active ports are recorded in `preferences.portHistory` and stopped history rows appear in the Popover when `Running only` is off
