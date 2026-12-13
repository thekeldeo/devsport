# Proposal
## Why
Build bursts trigger repeated console updates. The current process filter admits unrelated files and merged stderr.
## What Changes
- **BREAKING** Limit Node/npm app logs to stdout and explain unavailable capture.
- Bound update work during builds while preserving ordered recent lines.
## Capabilities
### New Capabilities
- `node-app-output` controls Node/npm console sources and burst delivery.
### Modified Capabilities
None.
## Impact
Supervisor, log service, console UI, tests and README. Preserve Docker and other runtimes.
