import AppKit

// Briefly outlines the actual frame in yellow when a window cannot reach the requested frame
// (e.g. min-size). The PreviewWindow exists only while visible, so nothing is held while idle.
final class MismatchIndicator {
    /// Difference in points above which requested and actual frames count as mismatched.
    static let tolerance: CGFloat = 2

    private var window: PreviewWindow?

    /// A new mismatch cancels the pending hide and restarts the timer.
    private var hideWorkItem: DispatchWorkItem?

    func showIfMismatched(requested: NSRect, actual: NSRect) {
        guard Self.isMismatch(requested: requested, actual: actual) else { return }

        let window = self.window ?? PreviewWindow()
        self.window = window
        window.style = .warning
        window.show(frame: actual)

        // One-shot deferred work, not polling: it fires once and leaves no timer behind.
        hideWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.window?.hide()
            self.window = nil
            self.hideWorkItem = nil
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Theme.Feedback.duration, execute: item)
    }

    static func isMismatch(requested: NSRect, actual: NSRect) -> Bool {
        abs(requested.origin.x - actual.origin.x) > tolerance
            || abs(requested.origin.y - actual.origin.y) > tolerance
            || abs(requested.width - actual.width) > tolerance
            || abs(requested.height - actual.height) > tolerance
    }
}
