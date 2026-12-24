# Spec Delta

## ADDED Requirements

### Requirement: Show each stopped process once per console tab
Every console tab SHALL show and count one History row for eligible records sharing a normalized nonempty command, working directory, process name and Docker origin across ports. The newest search match wins, with lower port first on ties. Display grouping SHALL preserve stored port records.

#### Scenario: Multi-port process
- **WHEN** MinIO has identical stopped records on 9000 and 9001 with equal timestamps
- **THEN** History shows one row for 9000 and counts one item

#### Scenario: Search a secondary port
- **WHEN** only port 9001 matches the search
- **THEN** History shows the matching row for 9001

#### Scenario: Separate projects
- **WHEN** the same command runs in two different directories
- **THEN** History shows both stopped processes
