import AppKit

/// App lifecycle and the menu bar item. LSUIElement = YES, so there is no Dock icon or main
/// window; the NSStatusItem is the only entry point.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    // Must be a stored property: as a local, ARC frees it and the icon disappears.
    private var statusItem: NSStatusItem?

    private var permissionStatusItem: NSMenuItem?

    // Key equivalent mirrors `hudHotkey`; updated by applySettings().
    private var showGridItem: NSMenuItem?

    private var restoreLayoutItem: NSMenuItem?
    private var autoRestoreItem: NSMenuItem?

    // Single shared instance so the HUD and keyboard shortcuts never stack two mismatch borders.
    private let feedback = MismatchIndicator()

    // `lazy` because property initializers cannot reference `self.feedback`.
    private lazy var overlay = OverlayController(feedback: feedback)
    private let hotkeys = HotkeyManager()
    private let runner = ActionRunner()

    private lazy var layouts = LayoutController(feedback: feedback)

    // `onApply` gets in-memory values after a save; returned failures show under the matching rows.
    // `@MainActor` only on these members: AppDelegate itself is created in a nonisolated context.
    @MainActor private lazy var settingsModel: SettingsModel = {
        let model = SettingsModel()
        // Lets callers check whether the model exists without forcing the lazy load.
        self.settingsModelIfLoaded = model
        model.onApply = { [weak self] settings, bindings in
            guard let self else { return [:] }
            let failures = self.registerShortcuts(settings: settings, bindings: bindings)
            self.applySettings(settings)
            return failures
        }
        model.lastGridSelectionProvider = { [weak self] in self?.overlay.lastGridSelection }
        model.onSaveCurrentLayout = { [weak self] in self?.layouts.saveCurrentLayout() }
        model.onRestoreLayout = { [weak self] layout in self?.layouts.restore(layout) }
        model.onShowWelcome = { [weak self] in self?.onboarding.show() }
        return model
    }()
    /// Same instance as `settingsModel` once created; nil until then.
    @MainActor private var settingsModelIfLoaded: SettingsModel?
    @MainActor private lazy var settingsWindow: SettingsWindowController = {
        let controller = SettingsWindowController(model: settingsModel)
        // Recording notifications are observed only while the window is open.
        controller.onWillShow = { [weak self] in self?.startObservingRecording() }
        controller.onDidClose = { [weak self] in self?.stopObservingRecording() }
        return controller
    }()

    @MainActor private lazy var onboarding = OnboardingWindowController()

    // Carbon hotkey ids: 1 = HUD toggle; shortcuts.json rows start at 100 (100 + index).
    // The gap is reserved for future fixed shortcuts.
    private static let toggleHotkeyID: UInt32 = 1
    private static let firstShortcutID: UInt32 = 100

    /// Hotkeys currently registered with Carbon (id → combo). Failed registrations are absent
    /// and get retried on the next apply.
    private var registered: [UInt32: Hotkey] = [:]
    /// Read by the Carbon handler at press time, so changing only the action needs no re-registration.
    private var shortcutActions: [UInt32: WindowAction] = [:]
    /// True while the settings recorder is capturing: Carbon registrations are removed so the
    /// pressed combo reaches the recorder even if it is already bound.
    private var hotkeysSuspended = false
    /// Returned while suspended so row warnings are not lost.
    private var lastRegistrationFailures: [String: String] = [:]
    private var recordingObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()
        // Hidden main menu so ⌘Q/⌘W/⌘C/⌘V/⌘A/⌘, work in the settings window.
        NSApp.mainMenu = MainMenu.make(openSettings: #selector(openSettings(_:)), target: self)

        // `[weak self]` avoids an AppDelegate → overlay → closure → AppDelegate cycle.
        overlay.onNoTarget = { [weak self] in
            self?.shakeStatusItem()
        }

        runner.onFrameApplied = { [weak self] requested, actual in
            self?.feedback.showIfMismatched(requested: requested, actual: actual)
        }

        // Files are read only at launch; afterwards Settings passes in-memory values via `onApply`.
        let settings = SettingsStore.load()
        registerShortcuts(settings: settings, bindings: ShortcutStore.load())
        applySettings(settings)

        // A single permanent observer reports TCC changes; the menu also re-checks on open.
        PermissionService.startObserving()
        NotificationCenter.default.addObserver(self, selector: #selector(permissionDidChange(_:)),
                                               name: PermissionService.didChangeNotification, object: nil)

        // AppKit already calls this on the main thread; `assumeIsolated` tells the compiler.
        MainActor.assumeIsolated {
            showOnboardingIfNeeded()
        }
    }

    /// Shows onboarding on first run; afterwards only the system prompt if permission is missing.
    @MainActor private func showOnboardingIfNeeded() {
        if OnboardingWindowController.hasCompletedOnboarding {
            PermissionService.requestIfNeeded()
        } else {
            onboarding.show()
        }
    }

    // MARK: - Hotkey registration

    /// Builds the desired registration set and applies only the difference to Carbon.
    /// Returns failures keyed by action id (`SettingsModel.hudFailureKey` for the HUD).
    ///
    /// Diffing avoids a window where all hotkeys are unregistered. Order matters: stale ids are
    /// removed before new ones are added, so swapping two combos (A↔B) does not hit
    /// "already registered". An action change with the same combo only updates `shortcutActions`.
    @discardableResult
    private func registerShortcuts(settings: AppSettings, bindings: [ShortcutBinding]) -> [String: String] {
        // `resumeHotkeys` calls back here with in-memory values once recording ends.
        guard !hotkeysSuspended else { return lastRegistrationFailures }

        // Unparseable HUD hotkey falls back to ⌘⇧D so the HUD is never unreachable.
        let hudHotkey: Hotkey
        if let combo = KeyCombo(parsing: settings.hudHotkey) {
            hudHotkey = combo.hotkey
        } else {
            NSLog("Parcel: hudHotkey '\(settings.hudHotkey)' is invalid, falling back to \(AppSettings.defaultHUDHotkey)")
            hudHotkey = .defaultToggle
        }

        // Empty keys = unbound saved selection; filtered out so validate() does not log it.
        var desired: [UInt32: (hotkey: Hotkey, failureKey: String)] = [
            Self.toggleHotkeyID: (hudHotkey, SettingsModel.hudFailureKey),
        ]
        var actions: [UInt32: WindowAction] = [:]
        let valid = ShortcutStore.validate(bindings.filter { !$0.keys.isEmpty })
        for (index, entry) in valid.enumerated() {
            guard let action = ActionCatalog.action(for: entry.binding.action) else {
                NSLog("Parcel: unknown action '\(entry.binding.action)' for \(entry.binding.keys)")
                continue
            }
            let id = Self.firstShortcutID + UInt32(index)
            desired[id] = (entry.combo.hotkey, entry.binding.action)
            actions[id] = action
        }
        shortcutActions = actions

        // 1) Remove ids that are gone or whose combo changed.
        for (id, hotkey) in registered where desired[id]?.hotkey != hotkey {
            hotkeys.unregister(id: id)
            registered[id] = nil
        }

        // 2) Register anything not yet registered (new, changed, or previously failed).
        var failures: [String: String] = [:]
        for (id, want) in desired.sorted(by: { $0.key < $1.key }) where registered[id] == nil {
            do {
                try hotkeys.register(want.hotkey, id: id) { [weak self] in
                    self?.hotkeyPressed(id: id)
                }
                registered[id] = want.hotkey
            } catch {
                // Typically the combo is taken by another app or the system; only this one is skipped.
                failures[want.failureKey] = Self.message(for: error)
                NSLog("Parcel: shortcut for '\(want.failureKey)' could not be registered: \(error)")
            }
        }

        lastRegistrationFailures = failures
        updateShowGridTitle(hudFailed: failures[SettingsModel.hudFailureKey] != nil)
        NSLog("Parcel: hotkeys registered: \(registered.count) (incl. HUD), failed: \(failures.count)")
        return failures
    }

    /// Carbon handler (main thread).
    private func hotkeyPressed(id: UInt32) {
        if id == Self.toggleHotkeyID {
            overlay.toggle()
        } else if let action = shortcutActions[id] {
            runner.perform(action)
        }
    }

    private static func message(for error: Error) -> String {
        if let error = error as? HotkeyManager.Error, error.isTakenElsewhere {
            return "Already taken by another app or the system"
        }
        return "Could not be registered (\(error))"
    }

    private func updateShowGridTitle(hudFailed: Bool) {
        showGridItem?.title = hudFailed ? "Show Grid (shortcut unavailable)" : "Show Grid"
    }

    // MARK: - Suspend during recording

    /// Without suspending, an already-bound combo (e.g. ⌃⌥←) would trigger its action in the
    /// background instead of reaching the recorder. Observers live only while Settings is open.
    @MainActor private func startObservingRecording() {
        guard recordingObservers.isEmpty else { return }
        let center = NotificationCenter.default
        recordingObservers = [
            center.addObserver(forName: .parcelHotkeyRecordingDidStart, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.suspendHotkeys() }
            },
            center.addObserver(forName: .parcelHotkeyRecordingDidEnd, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resumeHotkeys() }
            },
        ]
    }

    /// If the window closes mid-recording, DidEnd may arrive before or after observers are
    /// removed; resuming here covers both orders (`resumeHotkeys` is idempotent).
    @MainActor private func stopObservingRecording() {
        for observer in recordingObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        recordingObservers = []
        resumeHotkeys()
    }

    private func suspendHotkeys() {
        hotkeysSuspended = true
        hotkeys.unregisterAll()
        registered.removeAll()
    }

    /// Re-registers from the model's in-memory values (the recording may not be on disk yet).
    /// No-op when not suspended.
    @MainActor private func resumeHotkeys() {
        guard hotkeysSuspended else { return }
        hotkeysSuspended = false
        guard let model = settingsModelIfLoaded else { return }
        model.registrationFailures = registerShortcuts(settings: model.settings.clamped(), bindings: model.bindings)
    }

    // MARK: - Settings

    /// Never reads the file.
    private func applySettings(_ settings: AppSettings) {
        overlay.gridBase = settings.gridSize
        // Installs or removes the display-change observer (LayoutController.didSet).
        layouts.autoRestore = settings.autoRestoreLayouts

        // Same ⌘⇧D fallback as registerShortcuts so the menu never disagrees with the real hotkey.
        let combo = KeyCombo(parsing: settings.hudHotkey)
        let equivalent = combo?.menuKeyEquivalent ?? (key: "d", modifiers: [.command, .shift])
        showGridItem?.keyEquivalent = equivalent.key
        showGridItem?.keyEquivalentModifierMask = equivalent.modifiers
        // The HUD ignores the hotkey's own modifiers while they are still held after opening.
        // Taken from the real combo, not `equivalent`, which falls back for keys without a menu glyph.
        overlay.hotkeyModifiers = combo?.modifierFlags ?? [.command, .shift]
    }

    // MARK: - Menu setup

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Icon is set in refreshPermissionState() (badged when permission is missing).

        let menu = NSMenu()
        menu.delegate = self
        // Enabled state is managed manually for the permission row and "Restore Layout".
        menu.autoenablesItems = false

        let title = NSMenuItem(title: "Parcel", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)

        // Informational when granted; opens System Settings when not.
        let status = NSMenuItem(title: "", action: #selector(openPermissions(_:)), keyEquivalent: "")
        status.target = self
        menu.addItem(status)
        permissionStatusItem = status

        menu.addItem(.separator())

        // The key equivalent is display-only; the global trigger is the Carbon hotkey
        // (menu shortcuts work only while the app is active).
        let showGrid = NSMenuItem(title: "Show Grid", action: #selector(showGrid(_:)), keyEquivalent: "")
        showGrid.target = self
        menu.addItem(showGrid)
        showGridItem = showGrid

        menu.addItem(.separator())

        let layoutsMenu = NSMenu(title: "Layouts")
        layoutsMenu.autoenablesItems = false

        let saveLayout = NSMenuItem(title: "Save Layout for Current Displays",
                                    action: #selector(saveLayout(_:)), keyEquivalent: "")
        saveLayout.target = self
        layoutsMenu.addItem(saveLayout)

        let restoreLayout = NSMenuItem(title: "Restore Layout", action: #selector(restoreLayout(_:)), keyEquivalent: "")
        restoreLayout.target = self
        layoutsMenu.addItem(restoreLayout)
        restoreLayoutItem = restoreLayout

        layoutsMenu.addItem(.separator())

        let autoRestore = NSMenuItem(title: "Auto-restore on Display Change",
                                     action: #selector(toggleAutoRestore(_:)), keyEquivalent: "")
        autoRestore.target = self
        layoutsMenu.addItem(autoRestore)
        autoRestoreItem = autoRestore

        let layoutsItem = NSMenuItem(title: "Layouts", action: nil, keyEquivalent: "")
        layoutsItem.submenu = layoutsMenu
        menu.addItem(layoutsItem)

        menu.addItem(.separator())

        // On non-ANSI layouts (e.g. Turkish Q) the glyph shows a different letter: AppKit draws the
        // physical ANSI key. System apps show the same; it is not a bug.
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings(_:)), keyEquivalent: ",")
        settings.keyEquivalentModifierMask = [.command]
        settings.target = self
        menu.addItem(settings)

        let quit = NSMenuItem(title: "Quit Parcel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.keyEquivalentModifierMask = [.command]
        quit.target = NSApp
        menu.addItem(quit)

        item.menu = menu
        statusItem = item

        refreshPermissionState()
        refreshMenuState()
    }

    /// Permission row and menu bar icon.
    private func refreshPermissionState() {
        let granted = PermissionService.isTrusted

        permissionStatusItem?.title = granted ? "Accessibility: Granted" : "Accessibility: Required — click to fix"
        permissionStatusItem?.isEnabled = !granted

        statusItem?.button?.image = StatusItemIcon.image(warning: !granted)
    }

    /// Auto-restore state comes from the live value, not the file.
    private func refreshMenuState() {
        restoreLayoutItem?.isEnabled = layouts.hasLayoutForCurrentDisplays()
        autoRestoreItem?.state = layouts.autoRestore ? .on : .off
    }

    // MARK: - NSMenuDelegate

    // Permission or saved layouts may have changed since the last open.
    func menuWillOpen(_ menu: NSMenu) {
        refreshPermissionState()
        refreshMenuState()
    }

    // MARK: - Actions

    @objc private func showGrid(_ sender: Any?) {
        overlay.toggle()
    }

    /// Posted on the main thread, only when trust actually changes.
    @objc private func permissionDidChange(_ notification: Notification) {
        refreshPermissionState()
    }

    @objc private func openPermissions(_ sender: Any?) {
        PermissionService.openSystemSettings()
    }

    @MainActor @objc private func openSettings(_ sender: Any?) {
        settingsWindow.show()
    }

    // MARK: - Layouts

    // Menu actions write files directly. If Settings is loaded, flush pending edits first and
    // then reload only clean stores, so the next Settings save does not overwrite the menu change.

    @MainActor @objc private func saveLayout(_ sender: Any?) {
        settingsModelIfLoaded?.flushSave()
        layouts.saveCurrentLayout()
        settingsModelIfLoaded?.reloadClean()
    }

    @MainActor @objc private func restoreLayout(_ sender: Any?) {
        layouts.restoreLayout()
        settingsModelIfLoaded?.reloadClean()
    }

    /// Toggles from the live value, not the file.
    @MainActor @objc private func toggleAutoRestore(_ sender: Any?) {
        settingsModelIfLoaded?.flushSave()
        defer { settingsModelIfLoaded?.reloadClean() }
        var settings = SettingsStore.load()
        settings.autoRestoreLayouts = !layouts.autoRestore
        do {
            try SettingsStore.save(settings)
        } catch {
            NSLog("Parcel: settings.json could not be written: \(error)")
        }
        layouts.autoRestore = settings.autoRestoreLayouts
    }

    // MARK: - Termination

    /// Flushes a pending debounced save so quitting does not lose edits.
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            settingsModelIfLoaded?.flushSave()
        }
    }

    // MARK: - Feedback

    /// Shakes the menu bar icon ("no target window"). One-shot Core Animation, no timer.
    private func shakeStatusItem() {
        guard let button = statusItem?.button else { return }
        button.wantsLayer = true

        let shake = CAKeyframeAnimation(keyPath: "position.x")
        shake.values = [0, -4, 4, -3, 3, 0]
        // Additive offsets: no need to know the button's position, and it ends where it started.
        shake.isAdditive = true
        shake.duration = 0.3
        button.layer?.add(shake, forKey: "shake")
    }
}
