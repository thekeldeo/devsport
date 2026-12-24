# Proposal

## Why

A single MinIO command listening on ports 9000 and 9001 appears twice in console History.

## What Changes

- Show one matching stopped command per working directory and origin in each tab.
- Keep per-port storage and search, active rows and existing actions.

## Capabilities

### New Capabilities

### Modified Capabilities

- `port-history` groups multi-port commands in console History.

## Impact

RuntimeStore console projection and regression tests. No data migration.
