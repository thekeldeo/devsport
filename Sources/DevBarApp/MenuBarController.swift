import AppKit
import DevBarCore
import Observation
import SwiftUI

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate, NSPopoverDelegate {
    private let store: RuntimeStore
    private let onOpenConsole: () -> Void
    private let onOpenSettings: () -> Void
    private let onQuitAll: () -> Void

    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let contextMenu: NSMenu
    private var isStopped = false
    private var lastDisplayedPortCount: Int?
    private var isObservingPopoverSize = false

    init(
        store: RuntimeStore,
        onOpenConsole: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onQuitAll: @escaping () -> Void
    ) {
        self.store = store
        self.onOpenConsole = onOpenConsole
        self.onOpenSettings = onOpenSettings
        self.onQuitAll = onQuitAll

        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        self.contextMenu = NSMenu()

        super.init()

        configurePopover()
        configureContextMenu()
        configureStatusButton()
        observePortCount()
    }

    var isPopoverShown: Bool {
        popover.isShown
    }

    func closePopover() {
        if popover.isShown {
            popover.performClose(nil)
        }
    }

    func stop() {
        isStopped = true
        closePopover()
        popover.contentViewController = nil
    }

    private func configurePopover() {
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
    }

    private func makePopoverContentController() -> NSHostingController<MenuBarPopoverView> {
        let rootView = MenuBarPopoverView(
            store: store,
            onOpenConsole: { [weak self] in
                self?.closePopover()
                self?.onOpenConsole()
            },
            onOpenSettings: { [weak self] in
                self?.closePopover()
                self?.onOpenSettings()
            },
            onQuitAll: { [weak self] in
                self?.closePopover()
                self?.onQuitAll()
            }
        )

        let hostingController = NSHostingController(rootView: rootView)
        // Avoid [.preferredContentSize]: it triggers full ScrollView sizeThatFits +
        // NSPopoverFrame Auto Layout on every hover/display cycle. Size explicitly instead.
        hostingController.sizingOptions = []
        return hostingController
    }

    private func updatePopoverContentSize(for hostingController: NSHostingController<MenuBarPopoverView>) {
        let fitting = hostingController.sizeThatFits(in: NSSize(width: 448, height: 640))
        let targetSize = NSSize(width: 448, height: min(max(ceil(fitting.height), 180), 640))
        if abs(popover.contentSize.width - targetSize.width) > 0.5
            || abs(popover.contentSize.height - targetSize.height) > 0.5
        {
            popover.contentSize = targetSize
        }
    }

    private func observePopoverSizeWhileOpen() {
        guard !isStopped, popover.isShown,
              let hostingController = popover.contentViewController as? NSHostingController<MenuBarPopoverView>
        else {
            isObservingPopoverSize = false
            return
        }
        isObservingPopoverSize = true
        withObservationTracking {
            _ = store.popoverContentHeight
            _ = store.activeLogProcessID
            _ = store.lastErrorMessage
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observePopoverSizeWhileOpen()
            }
        }
        updatePopoverContentSize(for: hostingController)
    }

    private func configureContextMenu() {
        contextMenu.delegate = self

        let consoleItem = NSMenuItem(
            title: "Open Devsport Console",
            action: #selector(handleOpenConsoleFromMenu),
            keyEquivalent: ""
        )
        consoleItem.target = self

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(handleOpenSettingsFromMenu),
            keyEquivalent: ""
        )
        settingsItem.target = self

        let quitItem = NSMenuItem(
            title: "Quit Devsport",
            action: #selector(handleQuitAllFromMenu),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = [.command, .shift]
        quitItem.target = self

        contextMenu.addItem(consoleItem)
        contextMenu.addItem(settingsItem)
        contextMenu.addItem(NSMenuItem.separator())
        contextMenu.addItem(quitItem)
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.image = DevsportMark.menuBarTemplateImage
        button.toolTip = DevBarBuildInfo.appName
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func observePortCount() {
        guard !isStopped else { return }
        let count = withObservationTracking {
            store.activeDevPortCount
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observePortCount()
            }
        }
        updateStatusButton(activeDevPortCount: count)
    }

    private func updateStatusButton(activeDevPortCount: Int) {
        guard lastDisplayedPortCount != activeDevPortCount else { return }
        lastDisplayedPortCount = activeDevPortCount

        guard let button = statusItem.button else { return }
        button.image = DevsportMark.menuBarTemplateImage

        if activeDevPortCount > 0 {
            button.imagePosition = .imageLeading
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            button.attributedTitle = NSAttributedString(
                string: "\(activeDevPortCount)",
                attributes: [.font: font]
            )
        } else {
            button.imagePosition = .imageOnly
            button.attributedTitle = NSAttributedString(string: "")
        }
    }

    @objc private func handleStatusItemClick(_ sender: Any?) {
        let event = NSApp.currentEvent
        let action = AppQuitPolicy.menuBarClickAction(
            isRightClick: event?.type == .rightMouseUp || event?.type == .rightMouseDown,
            isControlPressed: event?.modifierFlags.contains(.control) == true
        )

        switch action {
        case .showContextMenu:
            showContextMenu()
        case .togglePopover:
            togglePopover()
        }
    }

    private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            let hostingController: NSHostingController<MenuBarPopoverView>
            if let existing = popover.contentViewController as? NSHostingController<MenuBarPopoverView> {
                hostingController = existing
            } else {
                hostingController = makePopoverContentController()
                popover.contentViewController = hostingController
            }
            updatePopoverContentSize(for: hostingController)
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            observePopoverSizeWhileOpen()
        }
    }

    private func showContextMenu() {
        closePopover()
        guard let button = statusItem.button else { return }
        statusItem.menu = contextMenu
        button.performClick(nil)
    }

    @objc private func handleOpenConsoleFromMenu() {
        closePopover()
        onOpenConsole()
    }

    @objc private func handleOpenSettingsFromMenu() {
        closePopover()
        onOpenSettings()
    }

    @objc private func handleQuitAllFromMenu() {
        closePopover()
        onQuitAll()
    }

    // MARK: - NSMenuDelegate

    func menuDidClose(_ menu: NSMenu) {
        if menu === contextMenu {
            statusItem.menu = nil
        }
    }

    // MARK: - NSPopoverDelegate

    func popoverWillShow(_ notification: Notification) {
        store.setPopoverOpen(true)
    }

    func popoverDidClose(_ notification: Notification) {
        isObservingPopoverSize = false
        store.setPopoverOpen(false)
        popover.contentViewController = nil
    }
}
