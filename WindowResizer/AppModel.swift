import AppKit
import Observation
import OSLog
import ServiceManagement

/// Remembers the last app that wasn't us, so a resize still targets the right window even if
/// our own popover has briefly become the active app.
@MainActor
final class FrontmostAppTracker: NSObject {
    private(set) var lastExternalApp: NSRunningApplication?

    override init() {
        super.init()
        if let front = NSWorkspace.shared.frontmostApplication, !front.isCurrentProcess {
            lastExternalApp = front
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    @objc private func appActivated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
            !app.isCurrentProcess
        else { return }
        lastExternalApp = app
    }
}

extension NSRunningApplication {
    fileprivate var isCurrentProcess: Bool {
        processIdentifier == NSRunningApplication.current.processIdentifier
    }
}

@MainActor
@Observable
final class AppModel {
    private enum Key {
        static let rows = "gridRows"
        static let columns = "gridColumns"
        static let didPromptForAccessibility = "didPromptForAccessibility"
    }

    // Grid size is persisted in UserDefaults and restored on launch.
    var rows: Int {
        didSet { defaults.set(rows, forKey: Key.rows) }
    }
    var columns: Int {
        didSet { defaults.set(columns, forKey: Key.columns) }
    }

    private(set) var isTrusted: Bool
    private(set) var launchAtLogin: Bool
    var statusMessage: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let tracker = FrontmostAppTracker()
    @ObservationIgnored private var trustObserver: NSObjectProtocol?
    @ObservationIgnored private let log = Logger(subsystem: "com.windowresizer", category: "AppModel")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [Key.rows: 4, Key.columns: 4])
        rows = Self.clamp(defaults.integer(forKey: Key.rows))
        columns = Self.clamp(defaults.integer(forKey: Key.columns))
        isTrusted = WindowManager.isTrusted()
        launchAtLogin = SMAppService.mainApp.status == .enabled

        // macOS posts this when any app's Accessibility trust changes. It fires slightly before the
        // new state is readable, so re-check after a short delay.
        trustObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                self?.refresh()
            }
        }
    }

    private static func clamp(_ value: Int) -> Int {
        min(max(value, FrameCalculator.gridRange.lowerBound), FrameCalculator.gridRange.upperBound)
    }

    // MARK: - Permission

    func refresh() {
        isTrusted = WindowManager.isTrusted()
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Shows the system Accessibility prompt once per install; after that the UI guides the user.
    func promptForAccessibilityOnFirstLaunch() {
        guard !isTrusted, !defaults.bool(forKey: Key.didPromptForAccessibility) else { return }
        defaults.set(true, forKey: Key.didPromptForAccessibility)
        _ = WindowManager.isTrusted(prompt: true)
    }

    func openAccessibilitySettings() {
        let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    // MARK: - Launch at login

    func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            log.error("Launch at login change failed: \(error.localizedDescription)")
            statusMessage = "Couldn't change Launch at Login: \(error.localizedDescription)"
        }
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
        launchAtLogin = service.status == .enabled
    }

    // MARK: - Window actions

    /// Returns `true` if the window was moved.
    @discardableResult
    func resize(cells: Set<GridCell>) -> Bool {
        let rows = rows, columns = columns
        return place { FrameCalculator.frame(for: cells, rows: rows, columns: columns, in: $0) }
    }

    @discardableResult
    func snap(_ position: SnapPosition) -> Bool {
        place { FrameCalculator.frame(for: position, in: $0) }
    }

    private var targetApp: NSRunningApplication? {
        if let front = NSWorkspace.shared.frontmostApplication, !front.isCurrentProcess { return front }
        if let last = tracker.lastExternalApp, !last.isTerminated { return last }
        return nil
    }

    private func place(_ frameFor: (CGRect) -> CGRect?) -> Bool {
        refresh()
        guard isTrusted else {
            statusMessage = "Allow Window Resizer in Accessibility settings first."
            _ = WindowManager.isTrusted(prompt: true)
            return false
        }
        do {
            guard let app = targetApp else { throw WindowError.noTargetApp }
            try WindowManager.place(windowOf: app, frameFor: frameFor)
            statusMessage = nil
            return true
        } catch {
            log.error("Resize failed: \(error.localizedDescription)")
            statusMessage = error.localizedDescription
            NSSound.beep()
            return false
        }
    }
}
