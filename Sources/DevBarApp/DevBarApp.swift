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

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let running = store.runningSupervisedProcesses()
        guard !running.isEmpty else {
            store.stop()
            return .terminateNow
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
            Task { @MainActor [store] in
                await store.stopAndTerminateSupervisedProcesses()
                NSApp.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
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
            ProcessConsoleWindowView(store: appDelegate.store)
        }
        .defaultSize(width: 1120, height: 720)

        MenuBarExtra {
            MenuBarPopoverView(store: appDelegate.store)
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: DevsportMark.menuBarTemplateImage)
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
