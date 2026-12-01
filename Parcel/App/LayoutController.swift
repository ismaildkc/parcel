import AppKit

/// Saves and restores layouts. With auto-restore on, a display-change observer restores the
/// matching layout once the configuration settles. Event-driven, no polling.
final class LayoutController {
    /// Wait for the display configuration to settle.
    private static let settleDelay: TimeInterval = 2.0
    /// The same configuration is not re-applied within this interval.
    private static let repeatGuard: TimeInterval = 5.0

    /// Not used during restore: dozens of windows move at once, so mismatches are only logged.
    /// Kept for future single-window operations.
    private let feedback: MismatchIndicator

    /// `autoRestoreLayouts`: the display observer exists only while true.
    /// Starts false; AppDelegate sets the real value in `applySettings`.
    var autoRestore: Bool = false {
        didSet {
            guard autoRestore != oldValue else { return }
            if autoRestore {
                installScreenObserver()
            } else {
                removeScreenObserver()
            }
        }
    }

    private var screenObserver: NSObjectProtocol?

    /// Debounced restore; each new notification reschedules it.
    private var pendingRestore: DispatchWorkItem?

    /// Guards against applying the same configuration twice.
    private var lastRestoredKey: DisplayConfigurationKey?
    private var lastRestoredAt: Date = .distantPast

    init(feedback: MismatchIndicator) {
        self.feedback = feedback
    }

    deinit {
        removeScreenObserver()
    }

    // MARK: - Save / restore

    /// Saves all standard windows for the current displays, replacing an existing entry.
    func saveCurrentLayout() {
        let displays = DisplayService.activeDisplays()
        do {
            let windows = try WindowService.visibleWindows()
            let layout = LayoutEngine.snapshot(windows: windows, displays: displays)
            try LayoutStore.upsert(layout)
            NSLog("Parcel/Layout: saved %d windows for displays %@ (%d displays)",
                  layout.windows.count, layout.configuration.string, displays.count)
        } catch {
            NSLog("Parcel/Layout: save failed: %@", String(describing: error))
        }
    }

    func restoreLayout() {
        let key = DisplayConfigurationKey(displays: DisplayService.activeDisplays())
        guard let layout = LayoutStore.load().layouts.first(where: { $0.configuration == key }) else {
            NSLog("Parcel/Layout: no layout saved for displays %@", key.string)
            return
        }
        apply(layout: layout)
    }

    /// Applies a specific layout against the current displays; LayoutEngine skips windows whose
    /// display is not connected.
    func restore(_ layout: Layout) {
        apply(layout: layout)
    }

    private func apply(layout: Layout) {
        let displays = DisplayService.activeDisplays()
        let key = layout.configuration

        let windows: [WindowInfo]
        do {
            windows = try WindowService.visibleWindows()
        } catch {
            NSLog("Parcel/Layout: restore failed, windows could not be listed: %@", String(describing: error))
            return
        }

        let placements = LayoutEngine.plan(layout: layout, windows: windows, displays: displays)

        let summary = apply(placements)
        lastRestoredKey = key
        lastRestoredAt = Date()
        NSLog("Parcel/Layout: restored %@ — applied %d, mismatched %d, failed %d (%d windows, %d saved)",
              key.string, summary.applied, summary.mismatched, summary.failed,
              windows.count, layout.windows.count)
    }

    func hasLayoutForCurrentDisplays() -> Bool {
        let key = DisplayConfigurationKey(displays: DisplayService.activeDisplays())
        return LayoutStore.load().layouts.contains { $0.configuration == key }
    }

    // MARK: - Display change observer

    private func installScreenObserver() {
        guard screenObserver == nil else { return }
        screenObserver = NotificationCenter.default.addObserver(
            forName: DisplayService.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.scheduleRestore()
        }
    }

    private func removeScreenObserver() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        pendingRestore?.cancel()
        pendingRestore = nil
    }

    /// macOS posts several notifications while a display settles (resolution, arrangement, main
    /// display). Each one cancels the previous one-shot work item, so restore runs once afterwards.
    private func scheduleRestore() {
        pendingRestore?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingRestore = nil

            let key = DisplayConfigurationKey(displays: DisplayService.activeDisplays())
            // Late notifications for a configuration that was just restored.
            if key == self.lastRestoredKey, Date().timeIntervalSince(self.lastRestoredAt) < Self.repeatGuard {
                NSLog("Parcel/Layout: displays %@ restored moments ago, skipping", key.string)
                return
            }
            guard self.hasLayoutForCurrentDisplays() else {
                NSLog("Parcel/Layout: displays changed to %@, no layout saved", key.string)
                return
            }
            self.restoreLayout()
        }
        pendingRestore = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleDelay, execute: item)
    }

    // MARK: - Apply

    private struct ApplySummary {
        var applied = 0
        var mismatched = 0
        var failed = 0
    }

    /// Mismatches (min-size) and errors are only logged; no border.
    private func apply(_ placements: [LayoutEngine.Placement]) -> ApplySummary {
        var summary = ApplySummary()
        for p in placements {
            do {
                let actual = try WindowService.setFrame(p.window, to: p.frame)
                summary.applied += 1
                if MismatchIndicator.isMismatch(requested: p.frame, actual: actual) {
                    summary.mismatched += 1
                    // Window titles are not logged (may contain personal data).
                    NSLog("Parcel/Layout: %@ (pid %d) requested %@ got %@",
                          p.window.bundleID ?? "?", p.window.pid, NSStringFromRect(p.frame), NSStringFromRect(actual))
                }
            } catch {
                summary.failed += 1
                NSLog("Parcel/Layout: %@ (pid %d) could not be moved: %@",
                      p.window.bundleID ?? "?", p.window.pid, String(describing: error))
            }
        }
        return summary
    }
}
