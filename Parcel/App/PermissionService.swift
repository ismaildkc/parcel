import AppKit
import ApplicationServices

/// Accessibility permission. The AX API is only available to user-approved, non-sandboxed apps.
enum PermissionService {
    /// Does not prompt.
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt if needed. May still return false right after the prompt.
    @discardableResult
    static func requestIfNeeded() -> Bool {
        if isTrusted { return true }

        // With the prompt option, macOS shows the dialog once and adds the app (disabled) to the list.
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options: NSDictionary = [promptKey: true]
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Opens Privacy & Security › Accessibility.
    static func openSystemSettings() {
        // Undocumented but widely used URL scheme.
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Observing changes

    /// Posted on the main thread when `isTrusted` actually changes. No payload; re-read `isTrusted`.
    static let didChangeNotification = Notification.Name("ParcelAccessibilityDidChange")

    /// Distributed notification TCC posts when the Accessibility list changes (undocumented).
    private static let tccNotification = Notification.Name("com.apple.accessibility.api")

    private static var lastKnown: Bool?

    private static var observer: NSObjectProtocol?

    private static var pendingCheck: DispatchWorkItem?

    /// Installs the single permanent observer (idempotent). No polling. The notification can
    /// arrive before `AXIsProcessTrusted` updates, so the check is deferred by 0.5 s.
    static func startObserving() {
        guard observer == nil else { return }
        lastKnown = isTrusted

        observer = DistributedNotificationCenter.default().addObserver(
            forName: tccNotification, object: nil, queue: .main
        ) { _ in
            scheduleCheck()
        }
    }

    private static func scheduleCheck() {
        pendingCheck?.cancel()
        let work = DispatchWorkItem { checkForChange() }
        pendingCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private static func checkForChange() {
        pendingCheck = nil
        let current = isTrusted
        guard current != lastKnown else { return }
        lastKnown = current
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }
}
