import SwiftUI
import AppKit
import Carbon.HIToolbox

// Hotkey recorder model: start recording, wait for a key, deliver a `KeyCombo`. The view is
// `ShortcutRow` in Components.swift.
//
// Local monitor only: it sees events sent to our own windows and needs no permission. A global
// monitor or CGEventTap would require Input Monitoring. Some combos are rejected because the
// hotkey is system-wide (rules in `KeyCombo.globalShortcutProblem`).

/// Owns the monitor and guarantees its removal on finish, cancel or disappearance.
///
/// Posts `.parcelHotkeyRecordingDidStart`/`DidEnd`; AppDelegate suspends Carbon registrations in
/// between so an already registered combo can be recorded again.
final class HotkeyRecorderModel: ObservableObject {
    @Published var isRecording = false
    @Published var problem: String?

    private var monitor: Any?
    /// Removes the monitor if the window closes mid-recording; exists only between start and stop.
    private var closeObserver: NSObjectProtocol?

    deinit { stop() }

    /// Starts recording; `onCombo` is called with the key and recording stops.
    func start(onCombo: @escaping (KeyCombo) -> Void) {
        stop()
        isRecording = true
        problem = nil

        // `onDisappear` is unreliable when the settings window closes (red button, ⌘W), and a
        // leftover monitor would swallow HUD keys, so watch the key window closing. The window is
        // held weakly; `hadWindow` tells "no key window" apart from "window was released". Without
        // a key window, only the then-key window's close counts, so other windows don't cancel.
        weak var recorderWindow = NSApp.keyWindow
        let hadWindow = recorderWindow != nil
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let closing = note.object as? NSWindow else { return }
            let matches = hadWindow ? closing === recorderWindow : closing === NSApp.keyWindow
            guard matches else { return }
            self?.stop()
        }

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, self.isRecording else { return event }

            // flagsChanged is only swallowed so modifiers don't type text; keyDown decides.
            guard event.type == .keyDown else { return nil }

            let keyCode = UInt32(event.keyCode)
            let modifiers = Self.carbonModifiers(from: event.modifierFlags)

            if Int(keyCode) == kVK_Escape {
                self.stop()
                return nil
            }

            // ⌘Q / ⌘W / ⌘, are app commands: they cancel like Esc instead of being recorded.
            if modifiers == UInt32(cmdKey),
               [kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_Comma].contains(Int(keyCode)) {
                self.stop()
                return nil
            }

            // Keys without a name would show as "key<n>"; stay in recording.
            guard KeyCombo.keyName(for: keyCode) != nil else {
                self.problem = "Unsupported key"
                return nil
            }

            let combo = KeyCombo(keyCode: keyCode, modifiers: modifiers)
            if let problem = combo.globalShortcutProblem {
                self.problem = problem
                return nil
            }

            self.problem = nil
            self.stop()
            onCombo(combo)
            return nil // swallowed; the key never reaches the window
        }

        NotificationCenter.default.post(name: .parcelHotkeyRecordingDidStart, object: self)
    }

    /// Removes the monitor and window observer; safe to call repeatedly.
    /// Posts DidEnd only if a recording was active.
    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
            self.closeObserver = nil
        }
        let wasRecording = isRecording
        isRecording = false
        if wasRecording {
            NotificationCenter.default.post(name: .parcelHotkeyRecordingDidEnd, object: self)
        }
    }

    /// AppKit modifier flags → Carbon mask expected by RegisterEventHotKey.
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        if flags.contains(.control) { mask |= UInt32(controlKey) }
        if flags.contains(.option)  { mask |= UInt32(optionKey) }
        if flags.contains(.command) { mask |= UInt32(cmdKey) }
        if flags.contains(.shift)   { mask |= UInt32(shiftKey) }
        return mask
    }
}
