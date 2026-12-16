# Tasks

## 1. Core Quit Routing Policy & Unit Tests

- [x] 1.1 Add `AppQuitDisposition` and `AppQuitPolicy` in `Sources/DevBarCore/` to resolve standard quit vs explicit whole-app quit vs system logout/restart/shutdown (`kAEQuitReason` / power-off flag), and verify `swift build` succeeds.
- [x] 1.2 Add unit tests in `Tests/DevBarCoreTests/AppQuitPolicyTests.swift` covering standard quit (`quitDesktopOnly`), explicit whole-app quit (`terminateApplication`), canceled full quit reset behavior, and system logout/restart/shutdown (`terminateApplication`), and verify `swift test --filter AppQuitPolicyTests` passes.

## 2. Native Menu Bar Status Item & Right-Click Context Menu

- [x] 2.1 Implement `MenuBarController` in `Sources/DevBarApp/` using `NSStatusItem` + `NSPopover` (hosting `MenuBarPopoverView` via `NSHostingController`), syncing `DevsportMark.menuBarTemplateImage` and `store.activeDevPortCount` via Swift Observation, toggling the popover on left-click, and presenting an `NSMenu` on right-click (or Control-click) with **Open Devsport Console**, **Settings…**, and **Quit Devsport** (`⇧⌘Q`), and verify `swift build` succeeds.
- [x] 2.2 Update `Sources/DevBarApp/Views/MenuBarPopoverView.swift` to accept explicit `onOpenConsole`, `onOpenSettings`, and `onQuitAll` closures (removing direct `NSApplication.shared.terminate(nil)` in the footer and `@Environment(\.openWindow)`/`openSettings` reliance inside the `NSPopover`), and verify `swift build` succeeds.

## 3. Desktop-Only Quit, Reopen Lifecycle & Keyboard Shortcuts

- [x] 3.1 Update `AppDelegate` and `DevBarApp` in `Sources/DevBarApp/DevBarApp.swift` to remove `MenuBarExtra`, own `MenuBarController`, route `applicationShouldTerminate(_:)` through `AppQuitPolicy` (closing desktop windows and switching to `.accessory` on desktop-only quit; running supervised-process confirmation and full termination on explicit full quit or OS shutdown/logout; resetting the explicit-quit flag on alert Cancel), and restore `.regular` activation policy on `applicationShouldHandleReopen` and menu bar Console/Settings actions. Verify `swift build` succeeds.
- [x] 3.2 Update `Sources/DevBarApp/Views/ProcessConsoleWindowView.swift` to register the SwiftUI `openWindow` and `openSettings` openers with `AppDelegate` on launch/appear so reopening Console or Settings from `.accessory` mode reliably restores `.regular` mode and presents the window. Verify `swift build` succeeds.
- [x] 3.3 Wire `CommandGroup(replacing: .appTermination)` in `DevBarApp.swift` (`Quit Desktop App` on `⌘Q`, `Quit Devsport` on `⇧⌘Q`) and install a local `NSEvent` `keyDown` monitor in `AppDelegate` so `Cmd+Shift+Q` triggers `quitWholeApplication()` both when desktop windows are active and when the menu bar popover is focused. Verify `swift build` succeeds.

## 4. Integration & Verification

- [x] 4.1 Run the full test suite (`swift test`) and app build (`swift build --product DevBarApp`) and verify all tests pass with zero build errors.
- [x] 4.2 Smoke-test the built app interactively on macOS: verify `Cmd+Q` / Dock Quit closes desktop windows and hides the Dock icon while keeping the menu bar item and supervised processes alive; verify reopening Console from the menu bar restores the Dock icon and window; verify left-click toggles the popover, right-click opens the context menu, and both right-click Quit and `Cmd+Shift+Q` quit the whole app (showing the confirmation alert if supervised processes are running).
