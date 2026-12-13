# Spec Delta

## Purpose

Enhances payload inspection inside Console Notes with SQL parameter interpolation, inline developer value decoders (JWTs, Unix timestamps, URL query strings, and stack-trace IDE links), interactive collapsible JSON trees with JSONPath copying, and full-height code block expansion.

## ADDED Requirements

### Requirement: SQL parameter binding and runnable SQL export
When a note contains a parameterized SQL query together with an associated parameter list or binding map in the same JSON payload or log message, the Notes inspector SHALL interpolate the parameters into a runnable SQL preview and provide a **Copy Runnable SQL** action.

#### Scenario: Binding positional SQL parameters from JSON sibling fields
- **WHEN** a note contains a JSON payload with a SQL field (for example, `SELECT * FROM orders WHERE user_id = $1 AND status = $2`) and a sibling parameter array field (such as `params`, `bindings`, `args`, or `values` containing `[42, "paid"]`)
- **THEN** the Embedded SQL section offers a **Copy Runnable SQL** action and preview showing `SELECT * FROM orders WHERE user_id = 42 AND status = 'paid'` with proper SQL literal quoting and escaping

#### Scenario: Binding question-mark placeholders and named parameters
- **WHEN** a note contains `?` positional placeholders with an array of bindings or `:name` / `@name` / `$name` placeholders with a matching parameter object
- **THEN** the runnable SQL formatter substitutes each placeholder cleanly without altering placeholders inside SQL string literals

#### Scenario: Hiding runnable SQL action when parameters are absent or incomplete
- **WHEN** a SQL note has no detectable parameter bindings or parameter placeholders do not match available bindings
- **THEN** the inspector retains standard **Copy Formatted SQL** and **Copy Raw SQL** actions without fabricating placeholder values

### Requirement: Inline developer value decoders
The Notes inspector SHALL detect common developer encodings inside a note's message and JSON values—specifically JWT tokens, Unix epoch timestamps, URLs with query parameters, and source code stack-trace locations—and surface compact decoded inspection chips without mutating the original payload.

#### Scenario: Decoding JWT tokens
- **WHEN** a note contains a three-segment base64url-encoded JWT (`header.payload.signature`)
- **THEN** the note card surfaces a **JWT** decoder chip that reveals the formatted JSON header, formatted JSON claims payload, human-readable `iat`/`exp`/`nbf` timestamps, and an explicit expired or valid status indicator relative to the current time

#### Scenario: Decoding Unix epoch timestamps
- **WHEN** a note contains plausible 10-digit (seconds) or 13-digit (milliseconds) Unix epoch timestamps in timestamp-like JSON fields or standalone numeric tokens
- **THEN** the note card surfaces an **Epoch** decoder chip displaying the converted UTC ISO-8601 and local timezone timestamps with one-click copy

#### Scenario: Breaking down URL query parameters
- **WHEN** a note contains an `http://` or `https://` URL with one or more query parameters
- **THEN** the note card surfaces a **URL** decoder chip displaying the base URL and percent-decoded key/value query parameter table with copy actions

#### Scenario: Opening detected stack-trace file locations in the user's preferred IDE
- **WHEN** a note contains a local file path with a line number (such as `/path/to/File.swift:42` or `src/server.ts:118:9`, resolved relative to the note's captured working directory when relative) and that file exists on disk
- **THEN** the note card surfaces a clickable source location chip that opens the file at that line in the user's preferred IDE (falling back to revealing or opening the file via macOS when no IDE is configured)

### Requirement: Interactive JSON tree folding, JSONPath copy, and full-height expansion
The Notes inspector SHALL allow developers to expand a formatted payload block to full height, collapse and expand JSON objects or arrays interactively, and copy any JSON node's JSONPath expression or value.

#### Scenario: Toggling full-height payload expansion
- **WHEN** a formatted JSON or SQL block exceeds the default compact preview height
- **THEN** the note card provides an **Expand Height** / **Compact Height** toggle so the developer can read the entire payload without cramped nested scrolling

#### Scenario: Folding JSON subtrees and copying JSONPath or values
- **WHEN** a note contains a formatted JSON object or array and the user switches to or interacts with the structured JSON tree view
- **THEN** the user can collapse and expand individual object or array nodes (seeing item/key counts when collapsed) and invoke one-click actions to copy the node's JSONPath (for example, `$.response.items[2].id`) or its formatted value
