# Spec Delta

## ADDED Requirements

### Requirement: Bounded structured content detection for high-noise logs
The system SHALL keep inline JSON and SQL badge detection bounded per log line so common bracketed log prefixes and large non-JSON payloads do not delay log rendering or badge updates during process switching and scrolling.

#### Scenario: Log lines with bracketed timestamps or service tags
- **WHEN** visible log lines contain bracketed non-JSON text such as timestamps or runner tags (for example `[13/Dec/2026:12:00:00 +0000]` or `[nodemon]`)
- **THEN** the lines render without showing a JSON pill and without queuing unnecessary structured-payload parsing work

#### Scenario: Large non-JSON object dumps in log lines
- **WHEN** a log line contains a large deeply nested non-JSON payload (such as an unquoted JavaScript object dump)
- **THEN** badge detection terminates within bounded scanning work and renders the line normally without stalling badge updates for neighboring valid JSON or SQL rows
