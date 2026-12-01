import XCTest
@testable import Parcel

/// SettingsModel tests: all three stores are redirected to a temp directory, never the real Application Support.
/// LoginItem is never touched: `launchAtLogin` stays equal to `LoginItem.isEnabled` after reload and
/// tests never change it, so `setEnabled` is never called.
/// Debounced saves are not awaited: tests write immediately via `flushSave()`.
@MainActor
final class SettingsModelTests: XCTestCase {
    private var tempDir: URL!
    private var settingsURL: URL { tempDir.appendingPathComponent("settings.json") }
    private var shortcutsURL: URL { tempDir.appendingPathComponent("shortcuts.json") }
    private var layoutsURL: URL { tempDir.appendingPathComponent("layouts.json") }

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParcelSettingsModelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        SettingsStore.fileURLOverride = settingsURL
        ShortcutStore.fileURLOverride = shortcutsURL
        LayoutStore.fileURLOverride = layoutsURL
    }

    override func tearDownWithError() throws {
        SettingsStore.fileURLOverride = nil
        ShortcutStore.fileURLOverride = nil
        LayoutStore.fileURLOverride = nil
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Helpers

    private func makeLayout(tag: String, name: String? = nil) -> Layout {
        let id = "A1F0C3D4-0000-0000-0000-00000000000\(tag)"
        return Layout(
            configuration: DisplayConfigurationKey(ids: [id]),
            savedAt: Date(timeIntervalSince1970: 1_700_000_000),
            windows: [
                WindowPlacement(bundleID: "com.apple.Safari", title: "", display: id,
                                x: 0, y: 0, width: 0.5, height: 1),
            ],
            name: name
        )
    }

    private let gridID = "grid:6x4:r0-1:c3-5"

    private func snapshot() throws -> [String: Data] {
        var result: [String: Data] = [:]
        for url in [settingsURL, shortcutsURL, layoutsURL] {
            result[url.lastPathComponent] = try Data(contentsOf: url)
        }
        return result
    }

    // MARK: - reload

    func testReloadLoadsDefaults() {
        let model = SettingsModel()

        XCTAssertEqual(model.settings, .default)
        XCTAssertEqual(model.settings.hudHotkey, "cmd+shift+d")
        XCTAssertEqual(model.bindings.count, 17)
        XCTAssertEqual(model.bindings, ShortcutStore.defaults)
        XCTAssertTrue(model.layouts.isEmpty)
        XCTAssertEqual(model.launchAtLogin, LoginItem.isEnabled)
        XCTAssertTrue(model.problems.isEmpty)
        XCTAssertTrue(model.validate().isEmpty, model.problems.joined(separator: "\n"))
        XCTAssertNil(model.hudHotkeyProblem)
    }

    /// reload does not trigger a save: edit → reload → flushSave must leave the file unchanged.
    func testReloadDiscardsEditsAndDoesNotSave() throws {
        let model = SettingsModel()
        let before = try snapshot()
        var applyCount = 0
        model.onApply = { _, _ in applyCount += 1; return [:] }

        model.settings.gridCols = 99
        model.setKeys("ctrl+alt+x", for: "leftHalf")
        XCTAssertFalse(model.validate().isEmpty)

        model.reload()
        XCTAssertEqual(model.settings.gridCols, 6)
        XCTAssertEqual(model.bindings[0], ShortcutStore.defaults[0])
        XCTAssertTrue(model.problems.isEmpty)

        model.flushSave() // nothing pending → nothing written
        XCTAssertEqual(try snapshot(), before)
        XCTAssertEqual(applyCount, 0)
    }

    // MARK: - keys / setKeys / remove

    func testKeysReturnsFirstBindingOrEmpty() {
        let model = SettingsModel()
        XCTAssertEqual(model.keys(for: "leftHalf"), "ctrl+alt+left")
        XCTAssertEqual(model.keys(for: "almostMaximize"), "")
        XCTAssertEqual(model.keys(for: gridID), "")

        // Same action twice: the first row wins.
        model.bindings.append(ShortcutBinding(keys: "ctrl+alt+9", action: "leftHalf"))
        XCTAssertEqual(model.keys(for: "leftHalf"), "ctrl+alt+left")
    }

    func testSetKeysUpdatesFirstRowInPlaceOrAppends() {
        let model = SettingsModel()

        model.setKeys("ctrl+alt+h", for: "leftHalf")
        XCTAssertEqual(model.bindings[0], ShortcutBinding(keys: "ctrl+alt+h", action: "leftHalf"))
        XCTAssertEqual(model.bindings.count, 17, "updated in place, no new row")

        model.setKeys("ctrl+alt+m", for: "almostMaximize")
        XCTAssertEqual(model.bindings.count, 18)
        XCTAssertEqual(model.bindings.last, ShortcutBinding(keys: "ctrl+alt+m", action: "almostMaximize"))
        XCTAssertEqual(model.keys(for: "almostMaximize"), "ctrl+alt+m")
    }

    func testSetKeysEmptyRemovesPresetRowButKeepsGridRow() {
        let model = SettingsModel()
        model.bindings.append(ShortcutBinding(keys: "ctrl+alt+1", action: gridID))

        model.setKeys("", for: "leftHalf")
        XCTAssertEqual(model.bindings.count, 17)
        XCTAssertFalse(model.bindings.contains { $0.action == "leftHalf" })
        XCTAssertEqual(model.keys(for: "leftHalf"), "")

        model.setKeys("", for: gridID)
        XCTAssertEqual(model.bindings.last, ShortcutBinding(keys: "", action: gridID), "grid row stays with empty keys")
    }

    func testRemoveBindingDropsAllRowsForAction() {
        let model = SettingsModel()
        model.bindings.append(ShortcutBinding(keys: "ctrl+alt+9", action: "center"))

        model.removeBinding(action: "center")
        XCTAssertEqual(model.bindings.count, 16)
        XCTAssertFalse(model.bindings.contains { $0.action == "center" })
    }

    // MARK: - Saved selections

    func testSavedSelectionsAreNonPresetRowsInFileOrder() {
        let model = SettingsModel()
        XCTAssertTrue(model.savedSelections.isEmpty)

        model.bindings.insert(ShortcutBinding(keys: "ctrl+alt+1", action: gridID), at: 0)
        model.bindings.append(ShortcutBinding(keys: "ctrl+alt+2", action: "flyAway"))

        XCTAssertEqual(model.savedSelections.map(\.action), [gridID, "flyAway"])
    }

    func testAddFromLastGridSelectionAppendsOnceWithEmptyKeys() {
        let model = SettingsModel()
        XCTAssertNil(model.lastGridSelection)
        model.addFromLastGridSelection()
        XCTAssertEqual(model.bindings.count, 17, "nothing is added without a provider")

        let action = GridAction(id: gridID)!
        model.lastGridSelectionProvider = { action }
        XCTAssertEqual(model.lastGridSelection, action)

        model.addFromLastGridSelection()
        XCTAssertEqual(model.bindings.count, 18)
        XCTAssertEqual(model.bindings.last, ShortcutBinding(keys: "", action: gridID))
        XCTAssertEqual(model.savedSelections.count, 1)

        model.addFromLastGridSelection()
        XCTAssertEqual(model.bindings.count, 18, "the same action is not added twice")
    }

    // MARK: - resetToDefaults

    func testResetToDefaultsRestoresOnlyTheGroup() {
        let model = SettingsModel()
        model.setKeys("ctrl+alt+1", for: "leftHalf")
        model.setKeys("", for: "rightHalf")                 // removed
        model.setKeys("ctrl+alt+2", for: "maximize")         // other group: must stay untouched
        model.setKeys("ctrl+alt+3", for: "almostMaximize")   // has no default
        model.bindings.append(ShortcutBinding(keys: "ctrl+alt+4", action: gridID))

        model.resetToDefaults(.halves)
        XCTAssertEqual(model.keys(for: "leftHalf"), "ctrl+alt+left")
        XCTAssertEqual(model.keys(for: "rightHalf"), "ctrl+alt+right")
        XCTAssertEqual(model.keys(for: "maximize"), "ctrl+alt+2")
        XCTAssertEqual(model.keys(for: "almostMaximize"), "ctrl+alt+3")
        XCTAssertEqual(model.keys(for: gridID), "ctrl+alt+4")

        model.resetToDefaults(.other)
        XCTAssertEqual(model.keys(for: "maximize"), "ctrl+alt+return")
        XCTAssertEqual(model.keys(for: "almostMaximize"), "", "a preset without a default is cleared")
        XCTAssertFalse(model.bindings.contains { $0.action == "almostMaximize" })
        XCTAssertEqual(model.keys(for: gridID), "ctrl+alt+4", "saved selections are untouched")

        // .grid and .savedSelections are no-ops.
        let before = model.bindings
        model.resetToDefaults(.grid)
        model.resetToDefaults(.savedSelections)
        XCTAssertEqual(model.bindings, before)
    }

    // MARK: - problem(for:) / hudHotkeyProblem

    func testProblemForCollisionShowsOnBothRows() {
        let model = SettingsModel()
        XCTAssertNil(model.problem(for: "leftHalf"))

        // Different spelling, same combo (KeyCombo equality compares codes, not text).
        model.setKeys("Alt+Ctrl+Left", for: "maximize")
        XCTAssertEqual(model.problem(for: "maximize"), "Collides with Left Half")
        XCTAssertEqual(model.problem(for: "leftHalf"), "Collides with Maximize")
        XCTAssertNil(model.problem(for: "rightHalf"))
    }

    func testProblemForHUDCollisionFormatAndUnknownAction() {
        let model = SettingsModel()

        model.setKeys("cmd+shift+d", for: "center")
        XCTAssertEqual(model.problem(for: "center"), "Collides with Show Grid")

        model.setKeys("xyz", for: "topHalf")
        XCTAssertEqual(model.problem(for: "topHalf"), "Invalid key format")

        model.bindings.append(ShortcutBinding(keys: "ctrl+alt+5", action: "flyAway"))
        XCTAssertEqual(model.problem(for: "flyAway"), "Unknown action")

        model.bindings.append(ShortcutBinding(keys: "", action: gridID))
        XCTAssertNil(model.problem(for: gridID), "a saved selection without keys is not a problem")
        XCTAssertNil(model.problem(for: "almostMaximize"), "a preset without a row is not a problem")
    }

    func testHUDHotkeyProblem() {
        let model = SettingsModel()
        XCTAssertNil(model.hudHotkeyProblem)

        model.settings.hudHotkey = "ctrl+alt+c" // center
        XCTAssertEqual(model.hudHotkeyProblem, "Collides with Center")

        model.settings.hudHotkey = "d"
        XCTAssertEqual(model.hudHotkeyProblem, "Invalid key format")
    }

    // MARK: - validate (list, for display)

    func testValidateFlagsBadKeyWithRowNumber() {
        let model = SettingsModel()
        model.bindings[2] = ShortcutBinding(keys: "xyz", action: "leftHalf")

        let problems = model.validate()
        XCTAssertEqual(problems, ["Shortcut 3: invalid key format: 'xyz'"])
        XCTAssertEqual(model.problems, problems)
    }

    func testValidateFlagsDuplicateComboOnLaterRowOnly() {
        let model = SettingsModel()
        model.bindings[4] = ShortcutBinding(keys: "Alt+Ctrl+Left", action: "maximize")

        let problems = model.validate()
        XCTAssertEqual(problems.count, 1)
        XCTAssertTrue(problems[0].hasPrefix("Shortcut 5:"), problems[0])
        XCTAssertTrue(problems[0].contains("shortcut 1"), problems[0])
    }

    func testValidateFlagsUnknownActionAndAcceptsGridIDs() {
        let model = SettingsModel()
        model.bindings[1] = ShortcutBinding(keys: "ctrl+alt+right", action: "flyAway")
        XCTAssertEqual(model.validate(), ["Shortcut 2: unknown action: 'flyAway'"])

        model.bindings[1] = ShortcutBinding(keys: "ctrl+alt+right", action: gridID)
        XCTAssertTrue(model.validate().isEmpty, model.problems.joined(separator: "\n"))

        model.bindings[1] = ShortcutBinding(keys: "ctrl+alt+right", action: "grid:6x4:r0-1")
        XCTAssertEqual(model.validate(), ["Shortcut 2: unknown action: 'grid:6x4:r0-1'"])
    }

    /// Empty keys mean "unbound", not a problem (ShortcutStore.validate skips them on save).
    func testValidateIgnoresEmptyKeys() {
        let model = SettingsModel()
        model.bindings.append(ShortcutBinding(keys: "", action: gridID))
        XCTAssertTrue(model.validate().isEmpty, model.problems.joined(separator: "\n"))
    }

    func testValidateFlagsHUDHotkeyProblems() {
        let model = SettingsModel()
        model.settings.hudHotkey = "ctrl+alt+c" // row 6: center
        let problems = model.validate()
        XCTAssertEqual(problems.count, 1)
        XCTAssertTrue(problems[0].hasPrefix("HUD hotkey"), problems[0])
        XCTAssertTrue(problems[0].contains("shortcut 6"), problems[0])

        model.settings.hudHotkey = "d"
        XCTAssertEqual(model.validate(), ["HUD hotkey: invalid key format: 'd'"])
    }

    func testValidateFlagsGridOutOfRange() {
        let model = SettingsModel()
        model.settings.gridCols = 0
        model.settings.gridRows = 25

        let problems = model.validate()
        XCTAssertEqual(problems.count, 2)
        XCTAssertTrue(problems[0].contains("columns"), problems[0])
        XCTAssertTrue(problems[1].contains("rows"), problems[1])

        model.settings.gridCols = 24
        model.settings.gridRows = 1
        XCTAssertTrue(model.validate().isEmpty)
    }

    // MARK: - Saving (debounced; flushSave in tests)

    func testFlushSaveWritesAllThreeFilesAndCallsApplyOnce() throws {
        let model = SettingsModel()
        // reload wrote the default files; delete them to see that a write really happens.
        for url in [settingsURL, shortcutsURL, layoutsURL] {
            try FileManager.default.removeItem(at: url)
        }
        var applyCount = 0
        model.onApply = { _, _ in applyCount += 1; return [:] }

        model.settings.gridCols = 8
        model.settings.gridRows = 6
        model.settings.hudHotkey = "cmd+shift+g"
        model.setKeys("ctrl+alt+1", for: gridID)
        model.layouts = [makeLayout(tag: "1", name: "Desk")]

        // Not written yet (the 0.3 s debounce is not awaited).
        XCTAssertFalse(FileManager.default.fileExists(atPath: settingsURL.path))
        XCTAssertEqual(applyCount, 0)

        model.flushSave()
        XCTAssertTrue(model.problems.isEmpty, model.problems.joined(separator: "\n"))
        XCTAssertEqual(applyCount, 1)
        XCTAssertEqual(SettingsStore.load(), model.settings)
        XCTAssertEqual(SettingsStore.load().hudHotkey, "cmd+shift+g")
        XCTAssertEqual(ShortcutStore.load().count, 18)
        XCTAssertEqual(ShortcutStore.load().last, ShortcutBinding(keys: "ctrl+alt+1", action: gridID))
        XCTAssertEqual(LayoutStore.load().layouts, model.layouts)
        XCTAssertEqual(LayoutStore.load().layouts[0].name, "Desk")

        // Second flush: nothing pending, onApply is not called again.
        model.flushSave()
        XCTAssertEqual(applyCount, 1)
    }

    /// Problematic values are still written: validation is display-only and never blocks saving.
    func testFlushSaveWritesEvenWithProblems() throws {
        let model = SettingsModel()
        var applyCount = 0
        model.onApply = { _, _ in applyCount += 1; return [:] }

        model.setKeys("xyz", for: "leftHalf")
        model.flushSave()

        XCTAssertEqual(model.problems, ["Shortcut 1: invalid key format: 'xyz'"])
        XCTAssertEqual(applyCount, 1)
        XCTAssertEqual(ShortcutStore.load()[0], ShortcutBinding(keys: "xyz", action: "leftHalf"))
    }

    /// After reload launchAtLogin equals the system state; saving does not change it (setEnabled is not called).
    func testFlushSaveLeavesLoginItemUntouchedWhenUnchanged() {
        let model = SettingsModel()
        XCTAssertEqual(model.launchAtLogin, LoginItem.isEnabled)

        model.settings.gridCols = 8
        model.flushSave()
        XCTAssertEqual(model.launchAtLogin, LoginItem.isEnabled)
        XCTAssertTrue(model.problems.isEmpty, model.problems.joined(separator: "\n"))
    }

    // MARK: - Dirty flags / reloadClean / onApply contract

    private func modificationDate(_ url: URL) throws -> Date {
        try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as! Date
    }

    /// Only grid changed → only settings.json is written; a layout saved from the menu to layouts.json survives.
    func testFlushSaveWritesOnlyDirtyStores() throws {
        let model = SettingsModel()
        let shortcutsBefore = try Data(contentsOf: shortcutsURL)
        let shortcutsDate = try modificationDate(shortcutsURL)

        // Layout saved from the menu while Settings is open (writes the file directly).
        let menuLayout = makeLayout(tag: "7", name: "From menu")
        try LayoutStore.save(LayoutFile(layouts: [menuLayout]))
        let layoutsBefore = try Data(contentsOf: layoutsURL)
        let layoutsDate = try modificationDate(layoutsURL)

        model.settings.gridCols = 9
        XCTAssertTrue(model.settingsDirty)
        XCTAssertFalse(model.bindingsDirty)
        XCTAssertFalse(model.layoutsDirty)
        model.flushSave()

        XCTAssertFalse(model.settingsDirty)
        XCTAssertEqual(SettingsStore.load().gridCols, 9)
        XCTAssertEqual(try Data(contentsOf: layoutsURL), layoutsBefore, "layouts.json must not be written")
        XCTAssertEqual(try modificationDate(layoutsURL), layoutsDate)
        XCTAssertEqual(LayoutStore.load().layouts, [menuLayout], "a layout saved from the menu must not be deleted")
        XCTAssertEqual(try Data(contentsOf: shortcutsURL), shortcutsBefore, "shortcuts.json must not be written")
        XCTAssertEqual(try modificationDate(shortcutsURL), shortcutsDate)
    }

    /// Only layouts changed → onApply is not called (nothing to apply to shortcuts/HUD).
    func testLayoutOnlyChangeDoesNotApply() throws {
        try LayoutStore.save(LayoutFile(layouts: [makeLayout(tag: "1")]))
        let model = SettingsModel()
        var applyCount = 0
        model.onApply = { _, _ in applyCount += 1; return [:] }

        model.renameLayout(at: 0, to: "Desk")
        model.flushSave()
        XCTAssertEqual(applyCount, 0)
        XCTAssertEqual(LayoutStore.load().layouts.map(\.name), ["Desk"])
    }

    /// reloadClean: clean stores refresh from disk, dirty ones (unsaved edits) are kept; schedules no save.
    func testReloadCleanRefreshesOnlyCleanStores() throws {
        let model = SettingsModel()
        model.setKeys("ctrl+alt+x", for: "leftHalf") // bindings dirty

        // The menu writes the files directly.
        let menuLayout = makeLayout(tag: "3")
        try LayoutStore.save(LayoutFile(layouts: [menuLayout]))
        var onDisk = SettingsStore.load()
        onDisk.autoRestoreLayouts.toggle()
        try SettingsStore.save(onDisk)
        try ShortcutStore.save([ShortcutBinding(keys: "ctrl+alt+q", action: "maximize")])

        model.reloadClean()
        XCTAssertEqual(model.layouts, [menuLayout])
        XCTAssertEqual(model.settings.autoRestoreLayouts, onDisk.autoRestoreLayouts)
        XCTAssertEqual(model.keys(for: "leftHalf"), "ctrl+alt+x", "dirty bindings must be kept")
        XCTAssertFalse(model.settingsDirty)
        XCTAssertFalse(model.layoutsDirty)
        XCTAssertTrue(model.bindingsDirty)

        // The pending save writes only bindings; what the menu wrote stays.
        model.flushSave()
        XCTAssertEqual(ShortcutStore.load().first, ShortcutBinding(keys: "ctrl+alt+x", action: "leftHalf"))
        XCTAssertEqual(LayoutStore.load().layouts, [menuLayout])
        XCTAssertEqual(SettingsStore.load().autoRestoreLayouts, onDisk.autoRestoreLayouts)
    }

    /// onApply receives in-memory values; returned registration errors surface as row problems (lowest priority).
    func testOnApplyReceivesInMemoryValuesAndSurfacesRegistrationFailures() {
        let model = SettingsModel()
        var received: (AppSettings, [ShortcutBinding])?
        model.onApply = { settings, bindings in
            received = (settings, bindings)
            return ["hud": "Already taken by another app or the system",
                    "leftHalf": "Already taken by another app or the system"]
        }

        model.settings.gridCols = 7
        model.flushSave()

        XCTAssertEqual(received?.0.gridCols, 7)
        XCTAssertEqual(received?.1, model.bindings)
        XCTAssertEqual(model.registrationFailures.count, 2)
        XCTAssertEqual(model.problem(for: "leftHalf"), "Already taken by another app or the system")
        XCTAssertEqual(model.hudHotkeyProblem, "Already taken by another app or the system")
        XCTAssertNil(model.problem(for: "rightHalf"))

        // Priority: a conflict outranks a registration error.
        model.setKeys("ctrl+alt+right", for: "leftHalf")
        XCTAssertEqual(model.problem(for: "leftHalf"), "Collides with Right Half")
    }

    /// System-wide dangerous combos (⌘Q, bare ⇧) show up on the row, in the HUD and in validate.
    func testGlobalShortcutProblemSurfaces() {
        let model = SettingsModel()
        model.setKeys("cmd+q", for: "leftHalf")
        model.settings.hudHotkey = "shift+d"

        let rowProblem = KeyCombo(parsing: "cmd+q")?.globalShortcutProblem
        let hudProblem = KeyCombo(parsing: "shift+d")?.globalShortcutProblem
        XCTAssertNotNil(rowProblem)
        XCTAssertNotNil(hudProblem)
        XCTAssertEqual(model.problem(for: "leftHalf"), rowProblem)
        XCTAssertEqual(model.hudHotkeyProblem, hudProblem)

        let problems = model.validate()
        XCTAssertTrue(problems.contains("Shortcut 1: \(rowProblem!)"), problems.joined(separator: "\n"))
        XCTAssertTrue(problems.contains("HUD hotkey: \(hudProblem!)"), problems.joined(separator: "\n"))
    }

    // MARK: - Layouts

    func testDeleteAndRenameLayoutAreWrittenOnFlush() throws {
        let a = makeLayout(tag: "1", name: "Desk")
        let b = makeLayout(tag: "2")
        try LayoutStore.save(LayoutFile(layouts: [a, b]))

        let model = SettingsModel()
        XCTAssertEqual(model.layouts, [a, b])
        XCTAssertEqual(SettingsModel.title(for: a), "Desk")
        XCTAssertEqual(SettingsModel.title(for: b), "Layout")

        model.deleteLayout(at: IndexSet(integer: 0))
        model.renameLayout(at: 0, to: "  Home  ")
        XCTAssertEqual(model.layouts.map(\.name), ["Home"])
        XCTAssertEqual(LayoutStore.load().layouts, [a, b], "the file must not change before flushSave")

        model.flushSave()
        XCTAssertEqual(LayoutStore.load().layouts.map(\.name), ["Home"])

        model.renameLayout(at: 0, to: "")
        XCTAssertNil(model.layouts[0].name, "empty name → nil")
        model.renameLayout(at: 9, to: "x") // invalid index: silently ignored
    }

    func testSaveCurrentLayoutFlushesThenCallsBackAndReloadsLayouts() throws {
        let a = makeLayout(tag: "1")
        try LayoutStore.save(LayoutFile(layouts: [a]))
        let model = SettingsModel()
        model.deleteLayout(at: IndexSet(integer: 0))

        let b = makeLayout(tag: "2")
        var called = 0
        model.onSaveCurrentLayout = {
            called += 1
            // Writes the file like AppDelegate does; the pending delete must already be written.
            XCTAssertEqual(LayoutStore.load().layouts, [], "flushSave must run before saving")
            try? LayoutStore.upsert(b)
        }

        model.saveCurrentLayout()
        XCTAssertEqual(called, 1)
        XCTAssertEqual(model.layouts, [b])
    }

    func testRestoreAndCanRestoreAndDisplayNames() {
        let model = SettingsModel()
        let layout = makeLayout(tag: "1")

        var restored: Layout?
        model.onRestoreLayout = { restored = $0 }
        model.restoreLayout(layout)
        XCTAssertEqual(restored, layout)

        // Made-up UUID belongs to no connected display.
        XCTAssertFalse(model.canRestore(layout))
        XCTAssertEqual(model.displayNames(for: layout), ["Disconnected (A1F0C3D4)"])

        let current = Layout(configuration: DisplayConfigurationKey(displays: DisplayService.activeDisplays()),
                             savedAt: Date(), windows: [])
        XCTAssertTrue(model.canRestore(current))
        XCTAssertEqual(model.displayNames(for: current).count, DisplayService.activeDisplays().count)

        // Parameterized variants (LayoutsPage computes once at the top of body) give the same result.
        let active = DisplayService.activeDisplays()
        let key = DisplayConfigurationKey(displays: active)
        XCTAssertTrue(model.canRestore(current, currentKey: key))
        XCTAssertFalse(model.canRestore(layout, currentKey: key))
        XCTAssertEqual(model.displayNames(for: layout, activeDisplays: active), ["Disconnected (A1F0C3D4)"])
    }

    func testShowWelcomeCallsBack() {
        let model = SettingsModel()
        model.showWelcome() // no crash when nil
        var called = 0
        model.onShowWelcome = { called += 1 }
        model.showWelcome()
        XCTAssertEqual(called, 1)
    }

    // MARK: - ShortcutGroup

    func testShortcutGroupsCoverEveryPresetOnce() {
        let all = ShortcutGroup.allCases.flatMap(\.presets)
        XCTAssertEqual(Set(all).count, all.count)
        XCTAssertEqual(Set(all), Set(Preset.allCases))
        XCTAssertTrue(ShortcutGroup.grid.presets.isEmpty)
        XCTAssertTrue(ShortcutGroup.savedSelections.presets.isEmpty)
        XCTAssertEqual(ShortcutGroup.allCases.map(\.title),
                       ["Grid", "Halves", "Thirds", "Quarters", "Other", "Saved Selections"])
    }

    // MARK: - Export / import, reset, load problems

    private var exportURL: URL { tempDir.appendingPathComponent("export.\(SettingsModel.exportFileExtension)") }

    func testExportImportRoundTripRestoresInMemoryValues() throws {
        let model = SettingsModel()
        model.settings.gridCols = 8
        model.settings.gridRows = 5
        model.settings.autoRestoreLayouts = false
        model.settings.hudHotkey = "cmd+shift+g"
        model.setKeys("ctrl+alt+1", for: gridID)
        model.setKeys("ctrl+alt+x", for: "leftHalf")
        model.layouts = [makeLayout(tag: "1", name: "Desk"), makeLayout(tag: "2")]
        let expectedSettings = model.settings
        let expectedBindings = model.bindings
        let expectedLayouts = model.layouts

        try model.exportSettings(to: exportURL)
        XCTAssertEqual(SettingsStore.load(), expectedSettings)
        let text = try String(contentsOf: exportURL, encoding: .utf8)
        XCTAssertTrue(text.contains("\"version\" : 1"), text)
        XCTAssertTrue(text.contains("2023-11-14T22:13:20Z"), text)

        // Reset everything to defaults (layouts deleted too), then import.
        model.resetToDefaults()
        model.layouts = []
        model.flushSave()
        XCTAssertEqual(model.settings, .default)

        var applied: (AppSettings, [ShortcutBinding])?
        model.onApply = { settings, bindings in applied = (settings, bindings); return ["leftHalf": "taken"] }
        try model.importSettings(from: exportURL)

        XCTAssertEqual(model.settings, expectedSettings)
        XCTAssertEqual(model.bindings, expectedBindings)
        XCTAssertEqual(model.layouts, expectedLayouts)
        XCTAssertEqual(SettingsStore.load(), expectedSettings)
        XCTAssertEqual(ShortcutStore.load(), expectedBindings)
        XCTAssertEqual(LayoutStore.load().layouts, expectedLayouts)
        XCTAssertEqual(applied?.0, expectedSettings)
        XCTAssertEqual(applied?.1, expectedBindings)
        XCTAssertEqual(model.registrationFailures, ["leftHalf": "taken"])
        XCTAssertFalse(model.settingsDirty || model.bindingsDirty || model.layoutsDirty)
    }

    func testImportClampsGrid() throws {
        let json = """
        {"version": 1, "settings": {"grid": {"cols": 99, "rows": 0}}, "shortcuts": [], "layouts": []}
        """
        try json.write(to: exportURL, atomically: true, encoding: .utf8)
        let model = SettingsModel()
        try model.importSettings(from: exportURL)
        XCTAssertEqual(model.settings.gridCols, 24)
        XCTAssertEqual(model.settings.gridRows, 1)
        XCTAssertTrue(model.bindings.isEmpty)
    }

    func testImportNewerVersionThrowsAndLeavesFilesUnchanged() throws {
        let model = SettingsModel()
        model.layouts = [makeLayout(tag: "1")]
        model.flushSave()
        let before = try snapshot()
        var applyCount = 0
        model.onApply = { _, _ in applyCount += 1; return [:] }

        let json = """
        {"version": 2, "settings": {"somethingNew": true}, "shortcuts": [], "layouts": []}
        """
        try json.write(to: exportURL, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(try model.importSettings(from: exportURL)) { error in
            XCTAssertEqual(error.localizedDescription, "This file was made by a newer Parcel.")
        }
        XCTAssertEqual(try snapshot(), before)
        XCTAssertEqual(applyCount, 0)
        XCTAssertEqual(model.layouts.count, 1)
    }

    func testImportMalformedJSONThrowsAndLeavesFilesUnchanged() throws {
        let model = SettingsModel()
        let before = try snapshot()
        try "{ not json".write(to: exportURL, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try model.importSettings(from: exportURL))

        // Correct version but a missing field: still nothing is written.
        try "{\"version\": 1, \"settings\": {\"grid\": {\"cols\": 4, \"rows\": 4}}}"
            .write(to: exportURL, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try model.importSettings(from: exportURL))

        XCTAssertEqual(try snapshot(), before)
        XCTAssertEqual(model.settings, .default)
    }

    func testResetToDefaultsRestoresSettingsAndShortcutsButKeepsLayouts() throws {
        let model = SettingsModel()
        model.settings.gridCols = 10
        model.settings.hudHotkey = "cmd+shift+g"
        model.setKeys("ctrl+alt+1", for: gridID)
        model.setKeys("ctrl+alt+x", for: "leftHalf")
        model.layouts = [makeLayout(tag: "1", name: "Desk")]
        model.flushSave()
        let loginBefore = model.launchAtLogin

        var applyCount = 0
        model.onApply = { _, _ in applyCount += 1; return [:] }
        model.resetToDefaults()

        XCTAssertEqual(applyCount, 1)
        XCTAssertEqual(model.settings, .default)
        XCTAssertEqual(model.bindings, ShortcutStore.defaults)
        XCTAssertEqual(SettingsStore.load(), .default)
        XCTAssertEqual(ShortcutStore.load(), ShortcutStore.defaults)
        XCTAssertEqual(model.layouts.map(\.name), ["Desk"])
        XCTAssertEqual(LayoutStore.load().layouts.map(\.name), ["Desk"])
        XCTAssertEqual(model.launchAtLogin, loginBefore)
    }

    func testCorruptShortcutsFileSurfacesInLoadProblemsAndClearsAfterGoodSave() throws {
        _ = SettingsModel() // writes the three default files
        let corrupt = "[{ broken"
        try corrupt.write(to: shortcutsURL, atomically: true, encoding: .utf8)

        let model = SettingsModel()
        XCTAssertEqual(ShortcutStore.lastLoadError, "shortcuts.json could not be read; defaults are in use.")
        XCTAssertNil(SettingsStore.lastLoadError)
        XCTAssertNil(LayoutStore.lastLoadError)
        XCTAssertEqual(model.loadProblems, ["shortcuts.json could not be read; defaults are in use."])
        XCTAssertEqual(model.bindings, ShortcutStore.defaults)
        // The corrupt file was left untouched.
        XCTAssertEqual(try String(contentsOf: shortcutsURL, encoding: .utf8), corrupt)

        // A shortcut change writes valid JSON → the warning clears right after the write,
        // without waiting for a reload.
        model.setKeys("ctrl+alt+x", for: "leftHalf")
        model.flushSave()
        XCTAssertTrue(model.loadProblems.isEmpty, model.loadProblems.joined(separator: "\n"))

        // Rereading shows no problem either (the file is now valid).
        model.reload()
        XCTAssertNil(ShortcutStore.lastLoadError)
        XCTAssertTrue(model.loadProblems.isEmpty, model.loadProblems.joined(separator: "\n"))
    }

    func testExportConstantsAndConfigFolder() {
        let model = SettingsModel()
        XCTAssertEqual(SettingsModel.exportFileExtension, "parcelsettings")
        XCTAssertEqual(SettingsModel.defaultExportFileName, "Parcel Settings.parcelsettings")
        XCTAssertEqual(model.configFolderURL.standardizedFileURL, tempDir.standardizedFileURL)
        XCTAssertFalse(model.optionKeyHeld)
    }
}
