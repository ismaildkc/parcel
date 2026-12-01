import Carbon.HIToolbox
import Foundation

// Carbon `RegisterEventHotKey` needs neither Accessibility nor Input Monitoring and only fires for
// registered combos, so there is no CGEventTap keyboard listening and no polling.

/// Carbon key code + modifier mask (cmdKey, shiftKey, optionKey, controlKey).
struct Hotkey: Equatable, Hashable {
    let keyCode: UInt32
    let modifiers: UInt32

    /// ⌘⇧D, the default HUD toggle.
    static let defaultToggle = Hotkey(keyCode: UInt32(kVK_ANSI_D), modifiers: UInt32(cmdKey | shiftKey))
}

final class HotkeyManager {
    enum Error: Swift.Error {
        /// `RegisterEventHotKey` failed (usually because another app owns the combo).
        case registrationFailed(OSStatus)
        case alreadyRegistered(id: UInt32)

        /// Another app or the system owns the combo (`eventHotKeyExistsErr`).
        var isTakenElsewhere: Bool {
            if case .registrationFailed(let status) = self {
                return status == OSStatus(eventHotKeyExistsErr)
            }
            return false
        }
    }

    /// Four-char signature ("PRCL") used to verify in the callback that the hotkey is ours.
    private static let signature: OSType = fourCharCode("PRCL")

    private struct Entry {
        let ref: EventHotKeyRef
        let handler: () -> Void
    }

    private var entries: [UInt32: Entry] = [:]

    /// One app-wide Carbon handler serves all hotkeys (the `EventHotKeyID` tells them apart).
    /// Installed on the first `register`, removed in deinit.
    private var eventHandlerRef: EventHandlerRef?

    init() {}

    deinit {
        unregisterAll()
        if let ref = eventHandlerRef {
            RemoveEventHandler(ref)
            eventHandlerRef = nil
        }
    }

    /// Registers the combo; `handler` runs on the main thread. `id` is caller-chosen and unique.
    func register(_ hotkey: Hotkey, id: UInt32, handler: @escaping () -> Void) throws {
        if entries[id] != nil {
            throw Error.alreadyRegistered(id: id)
        }

        try installEventHandlerIfNeeded()

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            hotkey.keyCode,
            hotkey.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )

        guard status == noErr, let ref else {
            // Usually another app or a system shortcut owns the combo.
            NSLog("Parcel/HotkeyManager: could not register hotkey (id=%u keyCode=%u modifiers=0x%X, OSStatus=%d). Another app probably owns this shortcut.",
                  id, hotkey.keyCode, hotkey.modifiers, status)
            throw Error.registrationFailed(status)
        }

        entries[id] = Entry(ref: ref, handler: handler)
    }

    func unregister(id: UInt32) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        UnregisterEventHotKey(entry.ref)
    }

    func unregisterAll() {
        for (_, entry) in entries {
            UnregisterEventHotKey(entry.ref)
        }
        entries.removeAll()
    }

    // MARK: - Carbon event handler

    private func installEventHandlerIfNeeded() throws {
        guard eventHandlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        // The Carbon callback is a C function and cannot capture `self`, so pass it as `userData`.
        // Unretained is safe because deinit removes the handler before the object dies.
        let userData = Unmanaged.passUnretained(self).toOpaque()

        var handlerRef: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            hotkeyEventCallback,
            1,
            &eventType,
            userData,
            &handlerRef
        )

        guard status == noErr, let handlerRef else {
            NSLog("Parcel/HotkeyManager: could not install Carbon event handler (OSStatus=%d).", status)
            throw Error.registrationFailed(status)
        }

        eventHandlerRef = handlerRef
    }

    fileprivate func dispatch(hotKeyID: EventHotKeyID) {
        guard hotKeyID.signature == Self.signature else { return }
        guard let entry = entries[hotKeyID.id] else { return }
        // Carbon already calls on the main thread; dispatching explicitly keeps AppKit work safe.
        let handler = entry.handler
        DispatchQueue.main.async {
            handler()
        }
    }

    private static func fourCharCode(_ string: String) -> OSType {
        var result: OSType = 0
        for byte in string.utf8.prefix(4) {
            result = (result << 8) | OSType(byte)
        }
        return result
    }
}

/// C-compatible callback; must be a free function without captures. Reaches `HotkeyManager` via `userData`.
private func hotkeyEventCallback(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return noErr }

    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return status }

    let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
    manager.dispatch(hotKeyID: hotKeyID)
    return noErr
}
