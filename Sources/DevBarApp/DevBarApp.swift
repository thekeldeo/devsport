import AppKit
import DevBarCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = RuntimeStore()

    private var menuBarController: MenuBarController?
    private var quitPolicy = AppQuitPolicy()
    private var openConsoleAction: (@MainActor () -> Void)?
    private var openSettingsAction: (@MainActor () -> Void)?
    private var keyMonitor: Any?
    private var powerOffObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        store.onOpenConsoleWindow = { [weak self] in
            self?.presentConsoleWindow()
        }

        menuBarController = MenuBarController(
            store: store,
            onOpenConsole: { [weak self] in
                self?.openConsoleFromMenuBar()
            },
            onOpenSettings: { [weak self] in
                self?.openSettingsFromMenuBar()
            },
            onQuitAll: { [weak self] in
                self?.quitWholeApplication()
            }
        )

        powerOffObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.quitPolicy.markSystemTermination()
            }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let relevantFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard AppQuitPolicy.isWholeAppQuitShortcut(
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                commandPressed: relevantFlags.contains(.command),
                shiftPressed: relevantFlags.contains(.shift),
                optionPressed: relevantFlags.contains(.option),
                controlPressed: relevantFlags.contains(.control)
            ) else {
                return event
            }

            let shouldConsume = MainActor.assumeIsolated { () -> Bool in
                guard let self, NSApp.modalWindow == nil else {
                    return false
                }
                Task { @MainActor [weak self] in
                    self?.quitWholeApplication()
                }
                return true
            }

            return shouldConsume ? nil : event
        }

        store.start()
    }

    func registerWindowOpeners(
        openConsole: @escaping @MainActor () -> Void,
        openSettings: @escaping @MainActor () -> Void
    ) {
        openConsoleAction = openConsole
        openSettingsAction = openSettings
    }

    func openConsoleFromMenuBar() {
        menuBarController?.closePopover()
        store.openConsoleWindow()
    }

    func openSettingsFromMenuBar() {
        menuBarController?.closePopover()
        restoreDesktopActivationPolicy()
        if let openSettingsAction {
            openSettingsAction()
        } else {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func quitDesktopApp() {
        menuBarController?.closePopover()
        for window in desktopWindows() {
            window.close()
        }
        NSApp.setActivationPolicy(.accessory)
    }

    func quitWholeApplication() {
        menuBarController?.closePopover()
        quitPolicy.requestExplicitFullQuit()
        NSApp.terminate(nil)
    }

    private func presentConsoleWindow() {
        menuBarController?.closePopover()
        restoreDesktopActivationPolicy()
        if let openConsoleAction {
            openConsoleAction()
        } else if let existing = desktopWindows().first {
            existing.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func restoreDesktopActivationPolicy() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func desktopWindows() -> [NSWindow] {
        NSApp.windows.filter { window in
            window.level == .normal
                && window.styleMask.contains(.titled)
                && (window.isVisible || window.isMiniaturized)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        restoreDesktopActivationPolicy()
        let windows = desktopWindows()
        if !flag || windows.isEmpty {
            store.openConsoleWindow()
        } else {
            windows.first?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let quitReason = AppQuitPolicy.quitReason(
            from: NSAppleEventManager.shared().currentAppleEvent
        )
        switch quitPolicy.resolve(quitReason: quitReason) {
        case .quitDesktopOnly:
            quitDesktopApp()
            return .terminateCancel
        case .terminateApplication:
            break
        }

        let running = store.runningSupervisedProcesses()
        guard !running.isEmpty else {
            menuBarController?.stop()
            store.stop()
            return .terminateNow
        }

        let isSystemTermination = AppQuitPolicy.isSystemTermination(
            quitReason: quitReason,
            willPowerOff: quitPolicy.isSystemTerminationRequested
        )
        if isSystemTermination {
            Task { @MainActor [weak self, store] in
                self?.menuBarController?.stop()
                await store.stopAndTerminateSupervisedProcesses()
                NSApp.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        let count = running.count
        alert.messageText = "Stop \(count) running process\(count == 1 ? "" : "es") and quit Devsport?"

        let previewLines = running.prefix(5).map { proc -> String in
            let portSuffix = proc.port.map { " (:\($0))" } ?? ""
            return "• \(proc.command)\(portSuffix)"
        }
        let extraCount = running.count - previewLines.count
        var details = "Quitting Devsport will also stop all processes started by Devsport:\n\n"
            + previewLines.joined(separator: "\n")
        if extraCount > 0 {
            details += "\n• …and \(extraCount) more"
        }
        alert.informativeText = details
        alert.addButton(withTitle: "Quit & Stop Processes")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            Task { @MainActor [weak self, store] in
                self?.menuBarController?.stop()
                await store.stopAndTerminateSupervisedProcesses()
                NSApp.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }

        quitPolicy.cancelExplicitFullQuit()
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let powerOffObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(powerOffObserver)
            self.powerOffObserver = nil
        }
        menuBarController?.stop()
        store.stop()
    }
}

#if !CONSOLE_BENCHMARK && !LAUNCH_SCREENSHOTS
@main
#endif
struct DevBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Devsport Console", id: "console") {
            ProcessConsoleWindowView(
                store: appDelegate.store,
                onRegisterWindowOpeners: { openConsole, openSettings in
                    appDelegate.registerWindowOpeners(
                        openConsole: openConsole,
                        openSettings: openSettings
                    )
                }
            )
        }
        .defaultSize(width: 1120, height: 720)
        .commands {
            CommandGroup(replacing: .appTermination) {
                Button("Quit Desktop App") {
                    appDelegate.quitDesktopApp()
                }
                .keyboardShortcut("q", modifiers: .command)

                Divider()

                Button("Quit Devsport") {
                    appDelegate.quitWholeApplication()
                }
                .keyboardShortcut("q", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView(store: appDelegate.store)
        }
    }
}
