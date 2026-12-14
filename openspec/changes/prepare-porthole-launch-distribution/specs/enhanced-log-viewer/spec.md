# Spec Delta

## ADDED Requirements

### Requirement: Optional Porthole attribution comment in AI exports
When export attribution is enabled in preferences (enabled by default, opt-out in Settings), `Copy for AI` and Notes AI Markdown exports SHALL include a subtle HTML comment (`<!-- Captured via Porthole Console ... -->`) immediately following the leading `# Porthole Log Context` or `# Porthole Console Notes` heading so pasted GitHub/PR/chat output preserves the H1 opening while crediting Porthole; when disabled in Settings, the comment SHALL be omitted.

#### Scenario: Copying log context for AI with attribution enabled by default
- **WHEN** the user triggers Copy for AI for `acme-api` listening on `:8080` (with optional Git branch metadata) while export attribution is enabled
- **THEN** the Markdown bundle begins with `# Porthole Log Context`, contains a `<!-- Captured via Porthole Console (acme-api :8080...) -->` comment line immediately after the heading, and preserves all service metadata, filters, and logs

#### Scenario: Exporting Console Notes or disabling export attribution in Settings
- **WHEN** the user disables export attribution in Settings and runs Copy for AI or Export to AI for Console Notes
- **THEN** the exported Markdown omits the `<!-- Captured via Porthole Console ... -->` HTML comment while keeping `# Porthole Log Context` or `# Porthole Console Notes` intact
