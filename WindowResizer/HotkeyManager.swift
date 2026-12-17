import Carbon.HIToolbox
import OSLog

/// Global ⌘⌥ shortcuts for quick snapping.
///
/// Uses Carbon `RegisterEventHotKey` rather than `NSEvent` monitors: it needs no Accessibility
/// permission, keeps working regardless of when permission is granted, and consumes the key press
/// so the frontmost app doesn't also receive it.
@MainActor
final class HotkeyManager {
    private static let log = Logger(subsystem: "com.windowresizer", category: "Hotkeys")
    private static let signature: OSType = 0x5752_535A  // 'WRSZ'

    private static let bindings: [(snap: SnapPosition, keyCode: Int)] = [
        (.leftHalf, kVK_LeftArrow),
        (.rightHalf, kVK_RightArrow),
        (.topHalf, kVK_UpArrow),
        (.bottomHalf, kVK_DownArrow),
        (.fullScreen, kVK_ANSI_F),
    ]

    private var handlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private let onSnap: (SnapPosition) -> Void

    init(onSnap: @escaping (SnapPosition) -> Void) {
        self.onSnap = onSnap
    }

    func register() {
        guard handlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }

                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                guard status == noErr else { return status }

                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                // Hotkey events are delivered on the main thread.
                MainActor.assumeIsolated { manager.handle(id: Int(hotKeyID.id)) }
                return noErr
            },
            1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
        guard status == noErr else {
            Self.log.error("InstallEventHandler failed: \(status)")
            return
        }

        for (index, binding) in Self.bindings.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(index))
            let result = RegisterEventHotKey(
                UInt32(binding.keyCode), UInt32(cmdKey | optionKey), id,
                GetApplicationEventTarget(), 0, &ref)
            if result == noErr, let ref {
                hotKeyRefs.append(ref)
            } else {
                // Typically another running copy of this app (or another app) already owns the chord.
                Self.log.error("Could not register hotkey for \(String(describing: binding.snap)): \(result)")
            }
        }
    }

    func unregister() {
        hotKeyRefs.forEach { UnregisterEventHotKey($0) }
        hotKeyRefs.removeAll()
        if let handlerRef { RemoveEventHandler(handlerRef) }
        handlerRef = nil
    }

    private func handle(id: Int) {
        guard Self.bindings.indices.contains(id) else { return }
        onSnap(Self.bindings[id].snap)
    }
}
