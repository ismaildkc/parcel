import AppKit

/// First-run window with two steps: request Accessibility, then show the HUD hotkey.
/// The step advances on its own via the permission-change notification, observed only while
/// the window is open. Plain AppKit: SwiftUI is reserved for the settings window.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    // MARK: - Completion flag

    private static let completedKey = "hasCompletedOnboarding"

    /// Reset with `defaults delete com.ismail.parcel`.
    static var hasCompletedOnboarding: Bool {
        get { UserDefaults.standard.bool(forKey: completedKey) }
        set { UserDefaults.standard.set(newValue, forKey: completedKey) }
    }

    // MARK: - State

    private enum Step {
        case permission
        case hotkey
    }

    private var step: Step = .permission
    private var window: NSWindow?
    private var isObservingPermission = false

    // Views are built once; steps only change text.
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let bodyLabel = NSTextField(wrappingLabelWithString: "")
    private let primaryButton = NSButton(title: "", target: nil, action: nil)

    // MARK: - Show / close

    /// Creates the window on first call; skips to the hotkey step if already trusted.
    func show() {
        let window = self.window ?? makeWindow()
        apply(step: PermissionService.isTrusted ? .hotkey : .permission)
        startObservingPermission()
        // macOS 14 cooperative activation can refuse `NSApp.activate()` and open the window behind
        // the active app. `ignoringOtherApps` is justified since the user just clicked our item;
        // `orderFrontRegardless` brings it forward without waiting for activation.
        NSApp.activate(ignoringOtherApps: true)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
    }

    /// Closing on the hotkey step (close button included) completes onboarding; closing on the
    /// permission step does not. Deactivating returns focus to the previous app.
    func windowWillClose(_ notification: Notification) {
        stopObservingPermission()
        if step == .hotkey {
            Self.hasCompletedOnboarding = true
        }
        NSApp.deactivate()
    }

    // MARK: - Permission changes

    private func startObservingPermission() {
        guard !isObservingPermission else { return }
        isObservingPermission = true
        NotificationCenter.default.addObserver(self, selector: #selector(permissionDidChange(_:)),
                                               name: PermissionService.didChangeNotification, object: nil)
    }

    private func stopObservingPermission() {
        guard isObservingPermission else { return }
        isObservingPermission = false
        NotificationCenter.default.removeObserver(self, name: PermissionService.didChangeNotification, object: nil)
    }

    @objc private func permissionDidChange(_ notification: Notification) {
        apply(step: PermissionService.isTrusted ? .hotkey : .permission)
    }

    // MARK: - Step content

    private func apply(step: Step) {
        self.step = step
        switch step {
        case .permission:
            titleLabel.stringValue = "Parcel needs Accessibility access to move windows"
            bodyLabel.stringValue = "Parcel uses it only to read and set window positions."
            primaryButton.title = "Open System Settings"
        case .hotkey:
            titleLabel.stringValue = "Press \(Self.hudHotkeyGlyphs()) on any window"
            bodyLabel.stringValue = "Drag across the grid to place the window. Esc closes it."
            primaryButton.title = "Done"
        }
    }

    @objc private func primaryAction(_ sender: Any?) {
        switch step {
        case .permission:
            // requestIfNeeded adds Parcel to the Accessibility list; then open the pane directly.
            PermissionService.requestIfNeeded()
            PermissionService.openSystemSettings()
        case .hotkey:
            Self.hasCompletedOnboarding = true
            window?.close()
        }
    }

    /// HUD hotkey as glyphs (e.g. "⌘⇧D"), built from KeyCombo's canonical text.
    private static func hudHotkeyGlyphs() -> String {
        guard let combo = KeyCombo(parsing: SettingsStore.load().hudHotkey) else { return "⌘⇧D" }

        let glyphs: [String: String] = [
            "ctrl": "⌃", "alt": "⌥", "cmd": "⌘", "shift": "⇧",
            "left": "←", "right": "→", "up": "↑", "down": "↓",
            "return": "↩", "escape": "⎋", "backspace": "⌫", "forwarddelete": "⌦",
            "tab": "⇥", "space": "Space", "home": "↖", "end": "↘", "pageup": "⇞", "pagedown": "⇟",
        ]
        return combo.description
            .split(separator: "+")
            .map { glyphs[String($0)] ?? String($0).uppercased() }
            .joined()
    }

    // MARK: - Window setup

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 360),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Welcome to Parcel"
        // Kept alive so "Show welcome again" can reopen it.
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = makeContentView()
        window.center()
        self.window = window
        return window
    }

    private func makeContentView() -> NSView {
        let content = NSView()

        let icon = NSImageView(image: NSApplication.shared.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 96),
            icon.heightAnchor.constraint(equalToConstant: 96),
        ])

        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.alignment = .center

        bodyLabel.font = .systemFont(ofSize: 13)
        bodyLabel.textColor = .secondaryLabelColor
        bodyLabel.alignment = .center

        primaryButton.bezelStyle = .rounded
        primaryButton.keyEquivalent = "\r"
        primaryButton.target = self
        primaryButton.action = #selector(primaryAction(_:))

        let stack = NSStackView(views: [icon, titleLabel, bodyLabel, primaryButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.setCustomSpacing(16, after: icon)
        stack.setCustomSpacing(16, after: bodyLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        // Wrapping labels need an explicit width or they overflow on a single line.
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: content.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -24),
            titleLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bodyLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        return content
    }
}
