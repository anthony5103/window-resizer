import AppKit
import ApplicationServices
import OSLog

enum WindowError: LocalizedError {
    case noTargetApp
    case noScreen
    case noWindow
    case fullScreen
    case notResizable
    case rejected

    var errorDescription: String? {
        switch self {
        case .noTargetApp: "No app to resize. Click a window first."
        case .noScreen: "No display found."
        case .noWindow: "That app has no window to resize."
        case .fullScreen: "Exit full screen mode before resizing this window."
        case .notResizable: "This window can't be resized."
        case .rejected: "The app refused the new size."
        }
    }
}

/// Moves and resizes other apps' windows through the Accessibility API.
/// All geometry here is in AX space: top-left origin, anchored at the primary display.
@MainActor
enum WindowManager {
    private static let log = Logger(subsystem: "com.windowresizer", category: "WindowManager")

    static func isTrusted(prompt: Bool = false) -> Bool {
        guard prompt else { return AXIsProcessTrusted() }
        // kAXTrustedCheckOptionPrompt is a mutable C global, which Swift 6 rejects; use its value.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Resizes the focused window of `app` to the frame `frameFor` computes from the visible area
    /// of the display the window is on (both in AX coordinates).
    static func place(
        windowOf app: NSRunningApplication,
        frameFor: (CGRect) -> CGRect?
    ) throws {
        // A hung target app would otherwise block the menu bar for ~6 seconds per call.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.0)

        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        guard let window = targetWindow(of: appElement) else { throw WindowError.noWindow }

        if boolValue(of: window, "AXFullScreen") == true { throw WindowError.fullScreen }

        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &settable) == .success,
            settable.boolValue
        else { throw WindowError.notResizable }

        guard let area = visibleArea(containing: frame(of: window)) else { throw WindowError.noScreen }
        guard let target = frameFor(area) else { throw WindowError.rejected }

        try apply(target, to: window, within: area)
    }

    // MARK: - Window lookup

    private static func targetWindow(of app: AXUIElement) -> AXUIElement? {
        if let focused = element(of: app, kAXFocusedWindowAttribute) { return focused }
        if let main = element(of: app, kAXMainWindowAttribute) { return main }

        var rawValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &rawValue) == .success,
            let windows = rawValue as? [AXUIElement]
        else { return nil }
        return windows.first { boolValue(of: $0, kAXMinimizedAttribute) != true }
    }

    private static func element(of parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        var rawValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, attribute as CFString, &rawValue) == .success,
            let value = rawValue,
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private static func boolValue(of element: AXUIElement, _ attribute: String) -> Bool? {
        var rawValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &rawValue) == .success
        else { return nil }
        return rawValue as? Bool
    }

    // MARK: - Geometry

    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let origin = axValue(of: window, kAXPositionAttribute, type: .cgPoint, as: CGPoint.self),
            let size = axValue(of: window, kAXSizeAttribute, type: .cgSize, as: CGSize.self)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func axValue<T>(
        of element: AXUIElement, _ attribute: String, type: AXValueType, as: T.Type
    ) -> T? {
        var rawValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &rawValue) == .success,
            let value = rawValue,
            CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }

        let storage = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { storage.deallocate() }
        guard AXValueGetValue(unsafeDowncast(value, to: AXValue.self), type, storage) else { return nil }
        return storage.pointee
    }

    /// Converts an AppKit rect (bottom-left origin) to AX space. The flip is always relative to
    /// the primary display, which is `NSScreen.screens[0]`, not `NSScreen.main`.
    private static func axRect(fromAppKit rect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The visible area (minus menu bar and Dock) of the display holding most of `windowFrame`.
    private static func visibleArea(containing windowFrame: CGRect?) -> CGRect? {
        var best: (screen: NSScreen, overlap: CGFloat)?
        if let windowFrame {
            for screen in NSScreen.screens {
                let overlap = axRect(fromAppKit: screen.frame).intersection(windowFrame)
                let area = overlap.isNull ? 0 : overlap.width * overlap.height
                if area > (best?.overlap ?? 0) { best = (screen, area) }
            }
        }
        guard let screen = best?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return nil }
        return axRect(fromAppKit: screen.visibleFrame)
    }

    // MARK: - Applying

    @discardableResult
    private static func setSize(_ size: CGSize, of window: AXUIElement) -> AXError {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return .failure }
        return AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
    }

    @discardableResult
    private static func setPosition(_ origin: CGPoint, of window: AXUIElement) -> AXError {
        var origin = origin
        guard let value = AXValueCreate(.cgPoint, &origin) else { return .failure }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
    }

    private static func apply(_ target: CGRect, to window: AXUIElement, within area: CGRect) throws {
        // Size, move, size again: the first size makes room so the move can't be clamped by the old
        // frame (e.g. when crossing displays); the second size undoes any clamping caused by the move.
        setSize(target.size, of: window)
        let moveResult = setPosition(target.origin, of: window)
        let sizeResult = setSize(target.size, of: window)

        // Apps with a minimum size or character-cell increments (Terminal) may not honour the size
        // exactly. Read it back and pull the window inside the visible area if it now overhangs.
        if let actual = frame(of: window) {
            var origin = actual.origin
            if actual.maxX > area.maxX { origin.x = max(area.minX, area.maxX - actual.width) }
            if actual.maxY > area.maxY { origin.y = max(area.minY, area.maxY - actual.height) }
            if origin != actual.origin { setPosition(origin, of: window) }
        }

        guard moveResult == .success, sizeResult == .success else {
            log.error("AX set failed: move=\(moveResult.rawValue) size=\(sizeResult.rawValue)")
            throw WindowError.rejected
        }
    }
}
