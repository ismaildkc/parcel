import AppKit

/// The only action-layer type that touches AX (through WindowService).
final class ActionRunner {
    /// Last result and its window, for cycling (1/2 → 2/3 → 1/3). The window is identified by
    /// pid + title because AXUIElement equality is unreliable across calls.
    private var last: (result: ActionResult, pid: pid_t, title: String)?

    /// Called after each successful `setFrame` with the requested and read-back frames.
    var onFrameApplied: ((_ requested: NSRect, _ actual: NSRect) -> Void)?

    init() {}

    /// Resolves and applies the action to the focused window. Failures are logged only.
    func perform(_ action: WindowAction) {
        let target: TargetWindow
        do {
            target = try WindowService.focusedWindow()
        } catch {
            NSLog("ActionRunner: focused window unavailable (%@): %@", action.id, String(describing: error))
            return
        }

        guard let frame = try? WindowService.frame(of: target) else {
            // Titles are not logged (may contain personal data).
            NSLog("ActionRunner: cannot read frame of window %@ pid=%d", target.bundleID ?? "?", target.pid)
            return
        }

        let displays = DisplayService.activeDisplays()
        let center = NSPoint(x: frame.midX, y: frame.midY)
        guard let display = DisplayService.display(containing: center) ?? displays.first else {
            NSLog("ActionRunner: no active display")
            return
        }

        // Cycling only continues on the same window.
        let lastResult: ActionResult?
        if let last, last.pid == target.pid, last.title == target.title {
            lastResult = last.result
        } else {
            lastResult = nil
        }

        let context = ActionContext(window: frame, display: display, displays: displays, lastResult: lastResult)
        guard let result = action.resolve(context) else {
            NSLog("ActionRunner: action %@ not applicable", action.id)
            return
        }

        let actual: NSRect
        do {
            actual = try WindowService.setFrame(target, to: result.frame)
        } catch {
            NSLog("ActionRunner: setFrame failed for %@: %@", action.id, String(describing: error))
            return
        }
        onFrameApplied?(result.frame, actual)

        // Store the requested frame, not the actual one: cycling compares the window against
        // `lastResult.frame`, and a min-size-constrained actual frame would never advance the cycle.
        last = (result, target.pid, target.title)
    }
}
