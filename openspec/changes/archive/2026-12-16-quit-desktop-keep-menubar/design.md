# Design

## Context

Devsport (`Sources/DevBarApp/DevBarApp.swift`) currently runs as a single macOS process initialized with `NSApp.setActivationPolicy(.regular)` and declares three SwiftUI scenes: `Window("Devsport Console", id: "console")`, `MenuBarExtra` (`.menuBarExtraStyle(.window)`), and `Settings`. Any quit action (`Cmd+Q`, app menu Quit, Dock icon Quit, or the popover's `Quit` button) invokes `NSApp.terminate`, routing into `AppDelegate.applicationShouldTerminate(_:)`, which terminates the entire process (after prompting if supervised processes are running).

See `proposal.md` for motivation and `specs/` for the target behavioral contract.

## Goals / Non-Goals

**Goals:**
- Route standard quit actions (`Cmd+Q`, app menu Quit, Dock Quit) to a desktop-only quit that closes desktop windows and transitions the app to `.accessory` activation policy (menu-bar-only) without stopping supervised processes.
- Restore `.regular` activation policy and show the requested desktop window whenever the user reopens Console or Settings from the menu bar or relaunches the app.
- Support left-click popover toggling and right-click (or Control-click) native context menu on the menu bar status item.
- Support explicit whole-application quit from `Cmd+Shift+Q` (both in desktop windows and when the menu bar popover is active), the menu bar right-click context menu, the popover footer Quit button, and macOS system logout/restart/shutdown.
- Keep quit-routing decision logic pure and unit-tested in `DevBarCore`.

**Non-Goals:**
- Splitting Devsport into two separate executables/processes (a helper daemon + desktop app); a single process switching between `.regular` and `.accessory` activation policies preserves shared `RuntimeStore` state and avoids IPC complexity.
- Registering a global system-wide hotkey for `Cmd+Shift+Q` when Devsport is not focused (doing so would hijack macOS's system Log Out shortcut outside Devsport).

## Decisions

### 1. Single-Process Activation Policy Switching (`.regular` ↔ `.accessory`)
- **Decision**: Keep Devsport as a single macOS process. On desktop-only quit, close desktop windows (`Process Log Console`, `Settings`, and any normal-level app windows) and call `NSApp.setActivationPolicy(.accessory)`. On reopen (from menu bar Console/Settings actions, right-click menu, or `applicationShouldHandleReopen`), call `NSApp.setActivationPolicy(.regular)`, activate the app, and open/focus the target window.
- **Rationale**: Switching activation policy hides the Dock icon and `Cmd+Tab` entry while keeping `NSStatusItem`, `RuntimeStore`, log buffers, and supervised child processes intact with zero IPC overhead.
- **Alternatives considered**:
  - *Separate menu bar helper process + desktop app process*: Rejected because it requires XPC/IPC to share `RuntimeStore`, supervised process handles, and live log streams, with significant packaging and lifecycle complexity.
  - *Leaving `.regular` policy active on `Cmd+Q` and only hiding windows*: Rejected because the app would remain in the Dock and `Cmd+Tab` switcher, contradicting "quit the desktop app only".

### 2. Native `NSStatusItem` + `NSPopover` Controller Replacing SwiftUI `MenuBarExtra`
- **Decision**: Replace `MenuBarExtra` in `DevBarApp.swift` with a `@MainActor` `MenuBarController` (owned by `AppDelegate`) backed by `NSStatusBar.system.statusItem(withLength: .variableLength)` and an `NSPopover` hosting `MenuBarPopoverView` via `NSHostingController`.
  - Observe `store.activeDevPortCount` with `withObservationTracking` to keep the status item icon (`DevsportMark.menuBarTemplateImage`) and optional monospaced port count badge in sync.
  - Configure `statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])`.
  - On left-click (without `.control` modifier): toggle the `NSPopover` (`.transient` behavior).
  - On right-click (or Control+left-click): dismiss the popover if open, attach an `NSMenu` to `statusItem.menu`, trigger `button.performClick(nil)`, and clear `statusItem.menu = nil` in `NSMenuDelegate.menuDidClose(_:)` so subsequent left-clicks resume toggling the popover.
  - Context menu includes: `Open Devsport Console`, `Settings…`, separator, and `Quit Devsport` (showing `⇧⌘Q`).
- **Rationale**: SwiftUI's `MenuBarExtra` does not expose a supported API for distinct left-click popover vs right-click context menu actions. `NSStatusItem` + `NSPopover` is standard AppKit, reliable across macOS 14+, and gives full control over event routing.
- **Alternatives considered**:
  - *Private/fragile `NSStatusBarButton` event swizzling over `MenuBarExtra`*: Rejected as brittle across macOS updates.

### 3. Unified Quit Routing & Testable Decision Policy (`AppQuitPolicy`)
- **Decision**: Add a small pure decision type in `DevBarCore` (e.g., `AppQuitDisposition` / `AppQuitPolicy.resolve(...)`) taking `(explicitFullQuit: Bool, isSystemTermination: Bool)` and returning `.quitDesktopOnly` vs `.terminateApplication`.
  - `AppDelegate` maintains `private var isExplicitFullQuitRequested = false` and `private var isSystemTerminationRequested = false` (also listening to `NSWorkspace.willPowerOffNotification` and checking `NSAppleEventManager.shared().currentAppleEvent` for `kAEQuitReason` matching logout/restart/shutdown).
  - `AppDelegate.quitWholeApplication()` sets `isExplicitFullQuitRequested = true` and calls `NSApp.terminate(nil)`.
  - Inside `applicationShouldTerminate(_:)`:
    - If `AppQuitPolicy.resolve(...)` returns `.quitDesktopOnly`: call `quitDesktopApp()` (close normal desktop windows, set `.accessory` policy) and return `.terminateCancel`.
    - If it returns `.terminateApplication`: run the existing supervised-process confirmation alert (skipping the alert or allowing normal termination if no supervised processes are running). If the user clicks Cancel, reset `isExplicitFullQuitRequested = false` and return `.terminateCancel`; otherwise stop the store/supervised processes and terminate.
- **Rationale**: Intercepting `applicationShouldTerminate(_:)` guarantees *every* standard quit vector (`Cmd+Q`, app menu Quit, Dock icon Quit) behaves identically without missing Dock Quit, while explicitly allowing full quit and OS shutdown/logout.

### 4. `Cmd+Q` and `Cmd+Shift+Q` Shortcut Wiring
- **Decision**:
  - In `DevBarApp.body`, use `.commands { CommandGroup(replacing: .appTermination) { ... } }` to provide:
    - `Quit Desktop App` (`⌘Q`) → `appDelegate.quitDesktopApp()`
    - `Quit Devsport` (`⇧⌘Q`) → `appDelegate.quitWholeApplication()`
  - In `AppDelegate.applicationDidFinishLaunching`, install a local `NSEvent.addLocalMonitorForEvents(matching: .keyDown)` that intercepts `Cmd+Shift+Q` (`modifiers == [.command, .shift]`, key `"q"`) and invokes `quitWholeApplication()`, returning `nil` so the event does not propagate to the Apple menu's Log Out item.
- **Rationale**: In `.accessory` mode (when only the menu bar popover is open), SwiftUI `CommandGroup` menus are inactive; the local `keyDown` monitor ensures `Cmd+Shift+Q` works both in desktop windows and while the menu bar popover is focused, and reliably takes precedence over the Apple menu's `⇧⌘Q` while Devsport is focused.

### 5. Bridging SwiftUI Window/Settings Openers from `NSPopover` and `AppDelegate`
- **Decision**: Because `MenuBarPopoverView` will be hosted in `NSHostingController` inside `NSPopover` (outside the SwiftUI `App` scene hierarchy), pass explicit closures (`onOpenConsole`, `onOpenSettings`, `onQuitAll`) to `MenuBarPopoverView` routed through `AppDelegate`.
  - Capture `openWindow` and `openSettings` from `ProcessConsoleWindowView` on launch (which opens immediately on startup) into `AppDelegate`, with fallback to ordering front any existing console window or invoking `Selector(("showSettingsWindow:"))` for Settings.
  - Before invoking either opener, `AppDelegate` dismisses the popover, sets `NSApp.setActivationPolicy(.regular)`, and calls `NSApp.activate(ignoringOtherApps: true)`.

## Risks / Trade-offs

- **Risk: `Cmd+Shift+Q` overlaps with macOS's system "Log Out…" shortcut** → Mitigation: Devsport only intercepts `Cmd+Shift+Q` locally when Devsport (its desktop window or menu bar popover) is focused, via `CommandGroup` and a local `NSEvent` monitor. Outside Devsport, macOS Log Out remains unaffected.
- **Risk: Switching to `.accessory` policy while `NSPopover` is open or transitioning focus** → Mitigation: `quitDesktopApp()` closes only regular desktop windows (`window.level == .normal` and not status-bar/popover windows), and reopening always restores `.regular` before activating and presenting the target window.
- **Risk: `NSPopover` dynamic sizing differs slightly from `MenuBarExtra(.window)`** → Mitigation: Configure `NSHostingController` with `sizingOptions = [.preferredContentSize]` and keep `MenuBarPopoverView`'s fixed width (`448`) and explicit scroll height logic intact, verifying popover layout visually.
- **Risk: System logout/restart blocked by `.terminateCancel`** → Mitigation: Inspect `kAEQuitReason` on the current AppleEvent and observe `NSWorkspace.willPowerOffNotification` so OS-initiated termination always resolves to `.terminateApplication`.
