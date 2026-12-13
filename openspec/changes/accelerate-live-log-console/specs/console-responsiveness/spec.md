# Spec Delta

## ADDED Requirements

### Requirement: Sustained live interaction
The console SHALL keep input, scrolling and tail updates responsive at full retention while preserving the ordered suffix of accepted output.

#### Scenario: Full multi-service feed
- **WHEN** four services deliver 2,000 numbered 160-byte lines per second in total for a minute at 10,000 retained rows on the reference Mac in release mode
- **THEN** p95 visible typing response is at most 50 ms, p95 newest-line display delay while following is at most 100 ms and at least 99% of continuous scroll frame intervals are at most 33.4 ms at 60 Hz
- **AND** the final 10,000 entries match the accepted sequence exactly

#### Scenario: Burst and exit
- **WHEN** a selected supervised process writes 50,000 lines including a final unterminated line and exits
- **THEN** the console converges on the last 5,000 lines exactly once in order and remains available for inspection

#### Scenario: Full drawer
- **WHEN** a supervised drawer following the tail receives new output at its retention limit
- **THEN** it displays the latest line even though the retained count stays constant

### Requirement: Stable reading position
The console SHALL preserve the reader's position when following is suspended and make returning to current output a single action.

#### Scenario: Rolling eviction
- **WHEN** the user pauses or scrolls into history and earlier entries expire
- **THEN** the first readable row keeps its screen offset while retained, and when it expires the oldest remaining visible row takes its place without resuming follow
- **AND** returning to latest shows the newest matching row without replaying intermediate positions

### Requirement: Consistent live search and actions
The console SHALL keep matches, highlights, navigation and actions consistent with the displayed selection and filters during incoming output.

#### Scenario: Changing search under load
- **WHEN** the user types successive queries, mutes a target and expands a structured block while new lines arrive
- **THEN** the final results include current matching additions, exclude expired or muted rows and support wrapped navigation through message and expanded text occurrences
- **AND** a delayed earlier query cannot overwrite those results

#### Scenario: Copy during rollover
- **WHEN** selected rows expire after the user invokes Copy Selected or AI export
- **THEN** the result contains the selected visible rows in order as of invocation with the corresponding service metadata

#### Scenario: Clear and switch
- **WHEN** a user clears output or switches targets during pending search, rendering or source work
- **THEN** stale work cannot restore cleared lines, reveal a previous target or apply its highlights to new rows
