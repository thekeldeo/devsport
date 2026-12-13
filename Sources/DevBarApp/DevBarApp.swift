import AppKit
import DevBarCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = RuntimeStore()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        store.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            store.openConsoleWindow()
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.stop()
    }
}

#if !CONSOLE_BENCHMARK
@main
#endif
struct DevBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Porthole Console", id: "console") {
            ProcessConsoleWindowView(store: appDelegate.store)
        }
        .defaultSize(width: 1120, height: 720)

        MenuBarExtra {
            MenuBarPopoverView(store: appDelegate.store)
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: PortholeMark.menuBarTemplateImage)
                if appDelegate.store.activeDevPortCount > 0 {
                    Text("\(appDelegate.store.activeDevPortCount)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(store: appDelegate.store)
        }
    }
}
