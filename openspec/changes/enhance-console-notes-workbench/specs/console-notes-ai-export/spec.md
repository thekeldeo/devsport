# Spec Delta

## Purpose

Enables developers to export curated Console Notes—including service metadata, timestamps, annotations, tags, and pretty-printed JSON or SQL payloads—as structured Markdown reports or directly into local AI coding CLI agents.

## ADDED Requirements

### Requirement: Copy curated Notes as structured Markdown
The Console **Notes** tab SHALL provide actions to copy either an individual note or the currently visible notes as a formatted Markdown document suitable for bug reports, pull requests, and AI prompts.

#### Scenario: Copying visible notes as a Markdown report
- **WHEN** the user triggers **Copy as Markdown** from the Notes toolbar while one or more notes match the active Notes search and filters
- **THEN** the system writes a Markdown document to the clipboard containing a header summary and one section per matching note in display order
- **AND** each note section includes its timestamp, service label (when present), source, severity, tags, user annotation, and fenced `json`, `sql`, or `log` code blocks using the note's formatted structured payloads

#### Scenario: Copying a single note as Markdown
- **WHEN** the user chooses **Copy as Markdown** from an individual note card's copy menu
- **THEN** the system writes a Markdown section for only that note, including its annotation, surrounding context lines (if captured), and formatted JSON or SQL fenced blocks

#### Scenario: Exporting Markdown when no notes match active filters
- **WHEN** the Notes tab has zero notes or active filters produce zero matching notes
- **THEN** the toolbar Markdown export action is disabled

### Requirement: Send Notes to local AI CLI agents
The Console **Notes** tab SHALL provide a **Send Notes to AI...** menu that copies the curated Notes Markdown bundle or launches any detected local AI coding CLI in the user's preferred terminal with a temporary Markdown file containing those notes.

#### Scenario: Launching a detected AI CLI with curated notes
- **WHEN** the user selects an installed AI CLI (such as Claude Code, Codex, Gemini CLI, or OpenCode) from the **Send Notes to AI...** menu in the Notes toolbar or on an individual note card
- **THEN** the system writes the curated Notes Markdown bundle to a private temporary file (`0600` permissions) and launches the selected CLI in the user's preferred terminal inside the first available note working directory (falling back to the user's home directory)
- **AND** displays a status confirmation naming the launched CLI and terminal

#### Scenario: Falling back to clipboard when terminal launch is unavailable
- **WHEN** the user triggers an AI CLI launch from Notes but no supported terminal is available or launching fails
- **THEN** the system copies the generated Notes Markdown bundle to the clipboard and displays an explanatory status message instead of failing silently

#### Scenario: Exporting a single note to AI
- **WHEN** the user triggers **Send to AI...** from an individual note card
- **THEN** the exported Markdown bundle includes only that note's metadata, annotation, context lines, and formatted payloads
