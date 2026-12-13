# Spec Delta

## Purpose

Give DevBar a consistent macOS interface for finding processes, reading logs and editing preferences.

## ADDED Requirements

### Requirement: System appearance
DevBar SHALL use macOS system typography, semantic backgrounds and standard control appearance across all windows, sheets and the menu bar popover.

#### Scenario: Change system appearance
- **WHEN** a user switches between light and dark appearance with a custom system accent
- **THEN** labels, fields and surfaces follow the active appearance and accent-aware controls use the system accent

### Requirement: Compact runtime navigation
The console sidebar and popover SHALL present runtime groups as flat sections with compact rows, native segmented category controls and a standard search field.

#### Scenario: Find and open a container
- **WHEN** a user selects Docker, searches for a container and opens its logs from the popover
- **THEN** the console shows the container with native sidebar selection and its log view
- **AND** both surfaces use section headings or separators without raised per-item cards

### Requirement: Accessible controls and status
DevBar SHALL communicate runtime status and severity independently of color and provide accessible names for icon actions and visible keyboard focus for focusable controls.

#### Scenario: Inspect without color
- **WHEN** a user views status indicators or log severity in grayscale
- **THEN** text or distinct labeled symbols identify each displayed state

#### Scenario: Navigate with a keyboard
- **WHEN** a user moves focus through runtime actions with macOS keyboard navigation enabled
- **THEN** the focused control is visibly identifiable and each icon action has a descriptive accessibility label

### Requirement: Log readability
The console and log drawer SHALL display monospaced output on an opaque system background with controls visually separate from the output.

#### Scenario: Inspect live output
- **WHEN** a user reads a multiline stream in either log surface
- **THEN** character columns align and content behind the window does not show through the log area

### Requirement: Native preference and project editing
Settings and the saved project editor SHALL use grouped, labeled fields and standard macOS controls for editing and navigation.

#### Scenario: Edit a project
- **WHEN** a user opens a saved project for editing
- **THEN** standard fields show existing values and native actions allow saving or cancelling with existing validation intact

#### Scenario: Browse settings
- **WHEN** a user switches among the four Settings sections
- **THEN** native navigation indicates the active section and related preferences appear together with their labels
