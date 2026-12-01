import AppKit
import Carbon.HIToolbox

// Owns the HUD flow: finds the target window, shows one OverlayPanel per screen (the one under
// the mouse becomes key) and moves the window on commit.
//
// Idle-zero rule: all listeners and panels exist only while the HUD is open. Permanent monitors
// would wake Parcel on every key, click and app switch even with the HUD closed.
final class OverlayController {
    private(set) var isVisible = false

    /// Called when there is no target window (e.g. the desktop is frontmost); the menu bar icon shakes.
    var onNoTarget: (() -> Void)?

    /// Last applied grid selection, copied by "Copy Last Grid Selection" for use in shortcuts.json.
    /// Kept after hide because the menu can only open while the HUD is closed.
    private(set) var lastGridSelection: GridAction?

    private let feedback: MismatchIndicator

    /// Base grid from settings; read on the next `show()`. Density (⌘/⌥) is applied to `model`.
    var gridBase: GridSize = .default

    /// Modifiers of the HUD hotkey. They may still be held at open and are ignored for density
    /// until released once (see `ignoredModifiers`).
    var hotkeyModifiers: NSEvent.ModifierFlags = [.command, .shift]

    init(feedback: MismatchIndicator) {
        self.feedback = feedback
    }

    // MARK: - State that lives only while the HUD is open

    private var target: TargetWindow?
    private var panels: [OverlayPanel] = []
    private var preview: PreviewWindow?
    private var model = GridModel(base: .default, density: .normal)

    /// Tab/⇧Tab/1-9 candidates: windows on the target's screen in z-order. Filled lazily on the
    /// first Tab because `WindowService.windows(on:)` walks every app's AX windows. Empty = not computed.
    private var candidates: [TargetWindow] = []
    private var candidateIndex = 0

    /// Hotkey modifiers held at open. Each drops out when released; pressing it again then changes
    /// density. So ⌘⇧D does not open at ⌘ density, but a held ⌥ outside the hotkey does apply.
    private var ignoredModifiers: NSEvent.ModifierFlags = []

    /// Pending single-click commit; cancelled by a double click (see `onCommit`).
    private var pendingCommit: DispatchWorkItem?

    private var keyMonitor: Any?
    private var flagsMonitor: Any?
    private var globalMouseMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?
    private var displayObserver: NSObjectProtocol?

    // MARK: - Public

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        guard !isVisible else { return }

        guard let target = try? WindowService.focusedWindow() else {
            onNoTarget?()
            return
        }
        self.target = target

        // Read once: `activeDisplays()` builds a UUID per screen.
        let displays = DisplayService.activeDisplays()
        guard !displays.isEmpty else {
            self.target = nil
            return
        }

        model = GridModel(base: gridBase, density: .normal)
        // Start at the right density if ⌘/⌥ is already held. `NSEvent.modifierFlags` reads the
        // current state without listening to events, so no Input Monitoring permission is needed.
        let flags = NSEvent.modifierFlags
        ignoredModifiers = flags.intersection(hotkeyModifiers).intersection([.command, .option])
        updateDensity(from: flags)
        let preview = PreviewWindow()
        self.preview = preview

        for display in displays {
            let panel = OverlayPanel(display: display, model: model)
            panel.setTarget(icon: target.icon, title: target.title)
            wireCallbacks(of: panel, for: display)
            panels.append(panel)
        }

        // Never `NSApp.activate`: the target window would lose focus.
        panels.forEach { $0.fadeIn() }
        let mouse = NSEvent.mouseLocation
        let mouseDisplayID = displays.first { $0.frame.contains(mouse) }?.id
        let keyPanel = panels.first { $0.display.id == mouseDisplayID } ?? panels.first
        keyPanel?.makeKey()

        installListeners()

        isVisible = true
    }

    func hide() {
        guard isVisible else { return }
        // Clear the flag first: notifications fired during teardown may re-enter hide().
        isVisible = false

        pendingCommit?.cancel()
        pendingCommit = nil

        removeListeners()

        preview?.hide()
        preview = nil

        // Panels must outlive the fade; the completion closure holds them until it ends.
        let closing = panels
        panels = []
        for panel in closing {
            panel.fadeOut {
                withExtendedLifetime(closing) {}
            }
        }

        target = nil
        candidates = []
        candidateIndex = 0
    }

    // MARK: - Target cycling (Tab / ⇧Tab / 1-9)

    private func ensureCandidates() {
        guard candidates.isEmpty, let target else { return }

        // Screen containing the window center (same rule as ActionRunner), else the primary
        // screen; if the frame is unreadable, the key panel's screen. Uses the panels' displays.
        var display: Display?
        if let frame = try? WindowService.frame(of: target) {
            let center = NSPoint(x: frame.midX, y: frame.midY)
            let displays = panels.map(\.display)
            display = displays.first { $0.frame.contains(center) } ?? displays.first { $0.isPrimary }
        }
        if display == nil {
            display = panels.first { $0.isKeyWindow }?.display ?? panels.first?.display
        }
        guard let display else { return }

        var list = (try? WindowService.windows(on: display)) ?? []

        // The current target may be missing from the list (title mismatch, frame drift); insert it
        // at 0 so cycling always starts from and returns to it.
        if let index = list.firstIndex(where: { $0.pid == target.pid && $0.title == target.title }) {
            candidateIndex = index
        } else {
            list.insert(target, at: 0)
            candidateIndex = 0
        }
        candidates = list
    }

    /// Tab (+1) / ⇧Tab (−1), wrapping.
    private func cycleTarget(by step: Int) {
        ensureCandidates()
        guard candidates.count > 1 else { return }
        let count = candidates.count
        // Swift's % can return negative values; normalize to 0…count-1.
        selectCandidate(at: ((candidateIndex + step) % count + count) % count)
    }

    /// 1-9: select the nth window; ignored if the list is shorter.
    private func selectTarget(number: Int) {
        ensureCandidates()
        let index = number - 1
        guard candidates.indices.contains(index) else { return }
        selectCandidate(at: index)
    }

    private func selectCandidate(at index: Int) {
        guard index != candidateIndex, candidates.indices.contains(index) else { return }
        candidateIndex = index
        let next = candidates[index]
        target = next

        // The old selection and preview belong to the previous target: clear them, undim, and
        // cancel any pending single-click commit.
        for panel in panels {
            panel.setTarget(icon: next.icon, title: next.title)
            panel.gridView.cancelDrag()
            panel.gridView.isDimmed = false
        }
        preview?.hide()
        pendingCommit?.cancel()
        pendingCommit = nil
    }

    // MARK: - Panel callbacks

    /// `[weak self]` avoids a cycle: self → panels → gridView → closure → self.
    private func wireCallbacks(of panel: OverlayPanel, for display: Display) {
        let grid = panel.gridView

        // Hover preview: faint on-screen preview of the cell under the cursor until any panel
        // has a selection; hidden when the cursor leaves (nil).
        grid.onHoverChanged = { [weak self] cell in
            guard let self, let preview = self.preview else { return }
            guard !self.panels.contains(where: { $0.gridView.selection != nil }) else { return }
            if let cell {
                preview.style = .hover
                preview.show(frame: self.model.frame(for: GridSelection(cell: cell), in: display.visibleFrame))
            } else {
                preview.hide()
            }
        }

        grid.onSelectionChanged = { [weak self] selection in
            guard let self else { return }
            let frame = self.model.frame(for: selection, in: display.visibleFrame)
            self.preview?.style = .preview
            self.preview?.show(frame: frame)
            // The dragged screen's panel stays live, the others dim.
            for other in self.panels {
                other.gridView.isDimmed = other.display.id != display.id
            }
        }

        grid.onCommit = { [weak self] selection in
            guard let self else { return }
            let frame = self.model.frame(for: selection, in: display.visibleFrame)
            // Recorded with the effective (density-applied) grid, clamped to 1…24 so the id parses back exactly.
            let action = GridAction(base: self.model.effective, selection: selection)

            let isSingleCell = selection.rows.count == 1 && selection.cols.count == 1
            guard isSingleCell else {
                self.lastGridSelection = action
                self.commit(frame: frame)
                return
            }

            // A single cell may be the first half of a double click: AppKit sends a mouseUp with
            // clickCount=1 before the clickCount=2 one. Committing now would close the HUD before
            // the second click, so wait briefly; `onDoubleClick` cancels this.
            self.pendingCommit?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.pendingCommit = nil
                self?.lastGridSelection = action
                self?.commit(frame: frame)
            }
            self.pendingCommit = work
            let delay = min(NSEvent.doubleClickInterval, 0.3)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }

        grid.onDoubleClick = { [weak self] in
            guard let self else { return }
            self.pendingCommit?.cancel()
            self.pendingCommit = nil
            let grid = self.model.effective
            self.lastGridSelection = GridAction(base: grid, selection: .all(in: grid))
            self.commit(frame: display.visibleFrame)
        }
    }

    /// Moves the target window and closes the HUD; errors are only logged.
    private func commit(frame: NSRect) {
        var actual: NSRect?
        if let target {
            do {
                actual = try WindowService.setFrame(target, to: frame)
                // Raise so a window picked with Tab is not left behind; no-op if already front.
                try WindowService.raise(target)
            } catch {
                NSLog("Parcel: window could not be moved/raised: \(error)")
            }
        }
        hide()
        // After hide() so the yellow outline is not covered by the fading panels.
        if let actual {
            feedback.showIfMismatched(requested: frame, actual: actual)
        }
    }

    // MARK: - Density (⌘ +2, ⌥ +3, ⌘⌥ +5)

    private func updateDensity(from rawFlags: NSEvent.ModifierFlags) {
        // A hotkey modifier counts again once released.
        ignoredModifiers = ignoredModifiers.intersection(rawFlags)
        let flags = rawFlags.subtracting(ignoredModifiers)
        let density: GridDensity
        switch (flags.contains(.command), flags.contains(.option)) {
        case (true, true): density = .commandOption
        case (false, true): density = .option
        case (true, false): density = .command
        case (false, false): density = .normal
        }
        guard density != model.density else { return }

        model.density = density

        // A density change resets the selection on all panels.
        for panel in panels {
            panel.gridView.model = model
            panel.gridView.cancelDrag()
            panel.gridView.isDimmed = false
        }
        preview?.hide()
        pendingCommit?.cancel()
        pendingCommit = nil
    }

    // MARK: - Listeners

    // Local monitors see events sent to our panels and can swallow them; the global mouse monitor
    // sees clicks going to other apps, i.e. outside the panels. No global key monitor: that would
    // need Input Monitoring.
    private func installListeners() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            // Esc; returning nil swallows the event (no beep).
            if event.keyCode == UInt16(kVK_Escape) {
                self.hide()
                return nil
            }
            // ⇧Tab has the same keyCode; direction comes from the modifier.
            if event.keyCode == UInt16(kVK_Tab) {
                self.cycleTarget(by: event.modifierFlags.contains(.shift) ? -1 : 1)
                return nil
            }
            // Physical key codes, not characters: ⌥ changes the character ("¡" for "1") and
            // layouts like AZERTY need ⇧ for digits.
            if let digit = Self.digitKeyCodes[Int(event.keyCode)] {
                self.selectTarget(number: digit)
                return nil
            }
            // Swallow other ⌘ keys: otherwise they reach the main menu (⌘Q quits, ⌘, opens Settings).
            if event.modifierFlags.contains(.command) {
                return nil
            }
            return event
        }

        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { [weak self] event in
            self?.updateDensity(from: event.modifierFlags)
            return event
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.hide()
        }

        // Switching to another app cancels; our own pid is ignored since the key panel can activate us.
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                self?.hide()
            }
        }

        // Screen configuration changed: panels are stale.
        displayObserver = NotificationCenter.default.addObserver(
            forName: DisplayService.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.hide()
        }
    }

    /// Top-row digit key codes are not contiguous, hence a table.
    private static let digitKeyCodes: [Int: Int] = [
        kVK_ANSI_1: 1, kVK_ANSI_2: 2, kVK_ANSI_3: 3, kVK_ANSI_4: 4, kVK_ANSI_5: 5,
        kVK_ANSI_6: 6, kVK_ANSI_7: 7, kVK_ANSI_8: 8, kVK_ANSI_9: 9,
    ]

    private func removeListeners() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
            self.flagsMonitor = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
        if let displayObserver {
            NotificationCenter.default.removeObserver(displayObserver)
            self.displayObserver = nil
        }
    }
}
