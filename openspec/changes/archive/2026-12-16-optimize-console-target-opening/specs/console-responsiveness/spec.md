# Spec Delta

## ADDED Requirements

### Requirement: Target selection on first display
When opening a known target, the console SHALL show the requested selection and Logs detail on first display without waiting for a pending inventory refresh or exposing another target's output.

#### Scenario: Open a known process during refresh
- **WHEN** a user opens a known process from the menu bar while discovery is delayed
- **THEN** the first visible console shows the correct tab, expanded group where applicable, selected process and its Logs detail
- **AND** search accepts input before discovery completes

#### Scenario: Reopen for a different busy target
- **WHEN** a user closes one target and opens another with retained and arriving output
- **THEN** only the new target's output appears from first display onward and retained and incoming lines appear in order without duplication within retention limits
