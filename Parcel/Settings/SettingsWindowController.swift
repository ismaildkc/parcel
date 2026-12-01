import AppKit
import SwiftUI

// Single settings window. The window and SwiftUI tree are released on close so a hidden window
// holds no backing store; the model lives on. NSObject because NSWindowDelegate is an ObjC protocol.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    let model: SettingsModel
    private var window: NSWindow?
    /// Local ⌥ monitor, installed only while the window is open (idle-zero rule). A local monitor
    /// sees only Parcel's own events and needs no Input Monitoring.
    private var flagsMonitor: Any?

    /// About to show a hidden window; AppDelegate installs its observers here.
    var onWillShow: (() -> Void)?
    /// Window closing; tears down what `onWillShow` installed.
    var onDidClose: (() -> Void)?

    init(model: SettingsModel) {
        self.model = model
        super.init()
    }

    func show() {
        let window = self.window ?? makeWindow()
        // Not reloaded while visible, so pending edits are not overwritten.
        if !window.isVisible {
            model.reload()
            onWillShow?()
            installFlagsMonitor()
        }
        // An LSUIElement app's window does not come forward on its own, and macOS 14 cooperative
        // activation may reject a plain `activate()`. `ignoringOtherApps` is legitimate here: the
        // user just clicked our menu bar item. `orderFrontRegardless` raises without waiting.
        NSApp.activate(ignoringOtherApps: true)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - NSWindowDelegate

    /// Flushes any pending debounced save, then deactivates: an LSUIElement app with no visible
    /// window does not hand focus back by itself, so keystrokes would go nowhere.
    func windowWillClose(_ notification: Notification) {
        // Hook first so suspended hotkeys are restored; the diff-based register in `onApply`
        // then leaves already registered ones alone.
        onDidClose?()
        removeFlagsMonitor()
        model.flushSave()
        NSApp.deactivate()
        // AppKit retains the window during close; the next `show()` builds a new one.
        window = nil
    }

    /// The local monitor cannot see ⌥ being released in another app, so reset it.
    func windowDidResignKey(_ notification: Notification) {
        model.optionKeyHeld = false
    }

    /// ⌥ may have changed while unfocused; read the current state.
    func windowDidBecomeKey(_ notification: Notification) {
        model.optionKeyHeld = NSEvent.modifierFlags.contains(.option)
    }

    // MARK: - ⌥ monitor

    private func installFlagsMonitor() {
        guard flagsMonitor == nil else { return }
        // ⌥ may already be held when the window opens.
        model.optionKeyHeld = NSEvent.modifierFlags.contains(.option)
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            // Observe only; the event is passed on (the hotkey recorder needs it too).
            // Local monitor blocks run on the main thread, hence `assumeIsolated`.
            let held = event.modifierFlags.contains(.option)
            MainActor.assumeIsolated {
                if let model = self?.model, model.optionKeyHeld != held {
                    model.optionKeyHeld = held
                }
            }
            return event
        }
    }

    private func removeFlagsMonitor() {
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
        }
        flagsMonitor = nil
        model.optionKeyHeld = false
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: SettingsTheme.Metrics.windowMinWidth,
                                height: SettingsTheme.Metrics.windowMinHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Parcel Settings"
        // Sidebar extends under the transparent title bar; the title lives in the sidebar.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.contentMinSize = NSSize(width: SettingsTheme.Metrics.windowMinWidth,
                                       height: SettingsTheme.Metrics.windowMinHeight)
        // Lifetime is managed by `self.window`; AppKit releasing on close would double-free under ARC.
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: SettingsView(model: model))
        window.center()
        self.window = window
        return window
    }
}
