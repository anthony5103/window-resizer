import AppKit
import Observation
import SwiftUI

@main
struct WindowResizerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    // The app lives entirely in the menu bar (LSUIElement), but SwiftUI requires one scene.
    var body: some Scene {
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private static let presets: [(rows: Int, columns: Int)] = [
        (1, 1), (2, 2), (3, 3), (4, 4), (2, 3), (3, 2), (4, 2), (2, 4),
    ]

    private let model = AppModel()
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var hotkeys: HotkeyManager?
    private var lastPopoverClose = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()
        setUpPopover()

        hotkeys = HotkeyManager { [weak self] position in
            guard let self, self.model.snap(position) else { return }
            self.popover?.performClose(nil)
        }
        hotkeys?.register()

        model.promptForAccessibilityOnFirstLaunch()
        updateStatusIcon()
        observeTrust()
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeys?.unregister()
    }

    // MARK: - Status item

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.action = #selector(statusItemClicked)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    private func updateStatusIcon() {
        let symbol = model.isTrusted ? "number" : "exclamationmark.triangle"
        let description = model.isTrusted ? "Window Resizer" : "Window Resizer needs Accessibility access"
        statusItem?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)
    }

    /// Re-runs whenever Accessibility trust changes, so the icon always reflects it.
    private func observeTrust() {
        withObservationTracking {
            _ = model.isTrusted
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.updateStatusIcon()
                self?.observeTrust()
            }
        }
    }

    @objc private func statusItemClicked() {
        guard let event = NSApp.currentEvent else {
            showPopover()
            return
        }
        if event.type == .rightMouseUp {
            statusItem?.menu = makeMenu()
            statusItem?.button?.performClick(nil)
            statusItem?.menu = nil
        } else if popover?.isShown == true {
            popover?.performClose(nil)
        } else if Date().timeIntervalSince(lastPopoverClose) > 0.2 {
            // A transient popover closes itself on the mouse-down of this click; without the time
            // check the mouse-up would immediately reopen it.
            showPopover()
        }
    }

    // MARK: - Popover

    private func setUpPopover() {
        let view = GridSelectionView(
            model: model,
            onResize: { [weak self] cells in
                guard let self, self.model.resize(cells: cells) else { return }
                self.popover?.performClose(nil)
            },
            onSnap: { [weak self] position in
                guard let self, self.model.snap(position) else { return }
                self.popover?.performClose(nil)
            })

        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = [.preferredContentSize]

        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = hosting
        popover.delegate = self
        self.popover = popover
    }

    private func showPopover() {
        guard let button = statusItem?.button, let popover, !popover.isShown else { return }
        model.refresh()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func popoverDidShow(_ notification: Notification) {
        popover?.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        lastPopoverClose = Date()
    }

    // MARK: - Right-click menu

    private func makeMenu() -> NSMenu {
        model.refresh()
        let menu = NSMenu()

        let gridMenu = NSMenu()
        for preset in Self.presets {
            let item = NSMenuItem(
                title: "\(preset.rows)x\(preset.columns)", action: #selector(selectPreset(_:)),
                keyEquivalent: "")
            item.target = self
            item.tag = preset.rows * 100 + preset.columns
            item.state = (model.rows == preset.rows && model.columns == preset.columns) ? .on : .off
            gridMenu.addItem(item)
        }
        let gridItem = NSMenuItem(title: "Grid Pattern", action: nil, keyEquivalent: "")
        gridItem.submenu = gridMenu
        menu.addItem(gridItem)

        let openItem = NSMenuItem(
            title: "Open Grid Selector", action: #selector(openGridSelector), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)
        menu.addItem(.separator())

        let loginItem = NSMenuItem(
            title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = model.launchAtLogin ? .on : .off
        menu.addItem(loginItem)

        if !model.isTrusted {
            let accessItem = NSMenuItem(
                title: "Grant Accessibility Access…", action: #selector(openAccessibilitySettings),
                keyEquivalent: "")
            accessItem.target = self
            menu.addItem(accessItem)
        }

        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(
                title: "Quit Window Resizer", action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"))
        return menu
    }

    @objc private func selectPreset(_ sender: NSMenuItem) {
        model.rows = sender.tag / 100
        model.columns = sender.tag % 100
    }

    @objc private func openGridSelector() {
        showPopover()
    }

    @objc private func toggleLaunchAtLogin() {
        model.setLaunchAtLogin(!model.launchAtLogin)
    }

    @objc private func openAccessibilitySettings() {
        model.openAccessibilitySettings()
    }
}
