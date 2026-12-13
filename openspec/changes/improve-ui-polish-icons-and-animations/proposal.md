# Proposal

## Why

Interactive rows and controls across the Menu Bar Popover and Process Console Window lack hover cursors, hover highlights, and consistent right-click editing shortcuts (for instance, `MenuBarPopoverView` has no context menus, and individual Saved Processes in the Console lack a direct right-click Edit action). In addition, waiting states feel abrupt with minimal static spinners, and all processes share generic SF Symbols instead of recognizable runtime and database icons.

## What Changes

- **Hover Cursors & Row Feedback**: Add pointing-hand hover cursors and subtle hover highlights on clickable rows and interactive controls in both `MenuBarPopoverView` and `ProcessConsoleWindowView`.
- **Right-Click Editing & Context Menus**: Add right-click context menus to Popover rows and direct "Edit Process..." / "Edit Project..." actions for Saved Projects and Saved Processes.
- **Waiting & Transition Animations**: Add smooth waiting and transition animations, including pulsing/animated `Starting...` and `Stopping...` states on process rows, an animated refresh indicator while polling, and loading feedback while attaching to a log stream.
- **Recognizable Process Icons**: Add a process icon resolver recognizing popular runtimes, package managers, tools, and databases (`node`, `npm`, `pnpm`, `yarn`, `bun`, `python`, `go`, `java`, `rust`/`cargo`, `postgres`, `mysql`, `mongodb`, `redis`, `minio`, `docker`, `nginx`, `vite`, etc.) with clean fallback icons.

## Capabilities

### New Capabilities
- `runtime-ux-polish-and-icons`: Hover cursors and highlights, right-click editing and popover context menus, animated waiting/transition states, and recognizable process/database icons across DevBar surfaces.

### Modified Capabilities
- `desktop-project-management`: Allow Menu Bar popover right-click context menus to expose `Edit Project...` and `Edit Process...` shortcuts that hand off to the Process Console Window editor sheet, and support single-process editing via `Edit Process...`.

## Impact

- `Sources/DevBarCore/` (process icon classification helper)
- `Sources/DevBarApp/Views/MenuBarPopoverView.swift`
- `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift`
- `Sources/DevBarApp/Views/RuntimeComponents.swift`
- `Resources/` (if bundled icon assets are used)
- `Tests/DevBarCoreTests/` (unit tests for icon resolution)
