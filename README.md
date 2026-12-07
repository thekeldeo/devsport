# DevBar

Lightweight native SwiftUI macOS menu bar manager for local development ports, processes, Git worktrees, and Docker Compose stacks.

## Milestone 1 Features

- **Menu Bar Runtime Popover (`MenuBarExtra`)**: Groups listening TCP ports and Docker Compose stacks by owning Git repository and checked-out worktree/branch, separating unattached dev runtimes from collapsed macOS/desktop noise (`:5000` AirPlay/ControlCenter, etc.).
- **Native `libproc` Adaptive Probing**: Inspects open sockets, `cwd`, CPU%, and memory footprint directly in-process via Darwin `<libproc.h>` (2s refresh while open, 15s while closed).
- **Root Command & Process-Group Supervisor**: Walks parent PIDs (`ppid`) up to the shell boundary so Kill (`SIGTERM` -> 3s grace -> `SIGKILL`) stops full dev process trees cleanly, and Restart relaunches via your login shell (`$SHELL -lic`) with a 500-line live in-memory log viewer.
- **Event-Driven Docker Compose Control**: Streams `docker events` across Docker Desktop, OrbStack, and Colima, attributing container ports via Compose working-directory labels and providing one-click stack `Start`, `Stop`, and `Restart`.
- **One-Click IDE & Terminal Handoff + Settings**: Open any workspace directly in your preferred IDE or Terminal, manage watched workspace root folders (`FSEvents`), pin per-workspace restart commands, and toggle Launch at Login.

## Build, Test & Package

```bash
# Run the full test suite
./scripts/run-tests.sh

# Build and sign the native macOS app bundle (outputs build/DevBar.app)
./scripts/bundle-app.sh

# Launch DevBar in the macOS menu bar
open build/DevBar.app
```
