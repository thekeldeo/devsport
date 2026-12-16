# Spec Delta

## ADDED Requirements

### Requirement: Optional Porthole attribution header on exported mprocs.yaml
When `includeExportAttribution` is enabled (the default, toggleable in Settings), exporting a saved project to `mprocs.yaml` SHALL prepend a valid YAML comment header (`# Generated with Porthole (https://porthole.app) — open in Porthole for 1-click Start All`) before `procs:`, and when disabled SHALL omit the attribution header while producing valid, re-importable `mprocs.yaml` in both modes.

#### Scenario: Exporting mprocs.yaml with attribution enabled by default
- **WHEN** a user exports a saved project to `mprocs.yaml` with default preferences
- **THEN** the exported YAML begins with `# Generated with Porthole (https://porthole.app) — open in Porthole for 1-click Start All`, remains valid `mprocs.yaml`, and re-imports cleanly into Porthole

#### Scenario: Exporting mprocs.yaml with export attribution disabled in Settings
- **WHEN** the user disables export attribution in Settings and exports a saved project to `mprocs.yaml`
- **THEN** the exported YAML starts directly with `procs:` without the Porthole attribution comment
