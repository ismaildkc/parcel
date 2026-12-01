import AppKit
import Combine

// Editable in-memory copy of the three JSON files (settings / shortcuts / layouts).
//
// No Save button: each change schedules a one-shot write 0.3 s later (DispatchWorkItem, no timer)
// and further changes push it back. Only dirty files are written, because the menu bar also
// writes layouts.json / settings.json and rewriting all three would clobber those changes.
// Validation is display-only and never blocks saving; the files remain the source of truth.

/// Sidebar pages; also used by the render mode.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general, shortcuts, layouts, about
    var id: String { rawValue }
}

/// Shortcut page groups in display order.
enum ShortcutGroup: CaseIterable, Identifiable {
    case grid, halves, thirds, quarters, other, savedSelections
    var id: Self { self }

    var title: String {
        switch self {
        case .grid:            return "Grid"
        case .halves:          return "Halves"
        case .thirds:          return "Thirds"
        case .quarters:        return "Quarters"
        case .other:           return "Other"
        case .savedSelections: return "Saved Selections"
        }
    }

    /// Preset actions in the group; empty for .grid (HUD hotkey) and .savedSelections (grid:… rows).
    var presets: [Preset] {
        switch self {
        case .grid, .savedSelections: return []
        case .halves:   return [.leftHalf, .rightHalf, .topHalf, .bottomHalf]
        case .thirds:   return [.leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds]
        case .quarters: return [.topLeft, .topRight, .bottomLeft, .bottomRight]
        case .other:    return [.maximize, .almostMaximize, .center, .nextDisplay, .previousDisplay]
        }
    }
}

@MainActor
final class SettingsModel: ObservableObject {
    @Published var selectedPage: SettingsPage = .general

    @Published var settings: AppSettings = .default
    /// shortcuts.json rows in file order. Views go through keys/setKeys/… instead of mutating directly.
    @Published var bindings: [ShortcutBinding] = []
    @Published var layouts: [Layout] = []
    /// Login item state, applied immediately in didSet; reverts to the system value on failure.
    @Published var launchAtLogin: Bool = false {
        didSet {
            // didSet rather than a Combine sink: the publisher fires in willSet, when reverting by
            // writing the same property would conflict with the outer assignment.
            guard !isReloading, !isApplyingLoginItem, oldValue != launchAtLogin else { return }
            launchAtLoginDidChange()
        }
    }
    /// Result of the last `validate()`; display only.
    @Published var problems: [String] = []
    /// Failed Carbon registrations: action id ("hud" for the HUD) → message shown under the row.
    @Published var registrationFailures: [String: String] = [:]
    /// Messages for unreadable (corrupt JSON) files, from the stores' `lastLoadError`.
    @Published var loadProblems: [String] = []
    /// True while ⌥ is held; updated only while the settings window is visible.
    @Published var optionKeyHeld = false

    /// Lets AppDelegate apply settings/shortcuts after a write, using in-memory values.
    /// Returns registration failures.
    var onApply: ((AppSettings, [ShortcutBinding]) -> [String: String])?
    var lastGridSelectionProvider: (() -> GridAction?)?
    var onSaveCurrentLayout: (() -> Void)?
    var onRestoreLayout: ((Layout) -> Void)?
    var onShowWelcome: (() -> Void)?

    /// Debounce delay: consecutive key recordings or stepper changes collapse into one write.
    private static let saveDelay: TimeInterval = 0.3

    private var cancellables = Set<AnyCancellable>()
    private var pendingSave: DispatchWorkItem?
    /// True during `reload()` so assignments do not schedule saves.
    private var isReloading = false
    /// True while reverting the login item so didSet does not reapply.
    private var isApplyingLoginItem = false
    /// Which stores differ from disk. Set by the sinks, cleared by a successful write.
    /// `flushSave` writes only dirty stores; `reloadClean` refreshes only clean ones.
    private(set) var settingsDirty = false
    private(set) var bindingsDirty = false
    private(set) var layoutsDirty = false
    /// Stores written successfully since the last load. Their old load error no longer applies
    /// (the file now holds our valid content) and is hidden until the store is re-read.
    private var writtenSinceLoad: Set<String> = []
    /// Last login item error; re-appended by `validate()` so it survives revalidation.
    private var loginItemProblem: String?

    init() {
        reload()

        // `dropFirst` skips the initial value; assignments during `reload()` neither save nor mark dirty.
        $settings.dropFirst().sink { [weak self] _ in
            guard let self, !self.isReloading else { return }
            self.settingsDirty = true
            self.scheduleSave()
        }.store(in: &cancellables)
        $bindings.dropFirst().sink { [weak self] _ in
            guard let self, !self.isReloading else { return }
            self.bindingsDirty = true
            self.scheduleSave()
        }.store(in: &cancellables)
        $layouts.dropFirst().sink { [weak self] _ in
            guard let self, !self.isReloading else { return }
            self.layoutsDirty = true
            self.scheduleSave()
        }.store(in: &cancellables)
    }

    // MARK: - Load / save

    /// Re-reads all three files and the login state; cancels any pending save. Does not save.
    func reload() {
        pendingSave?.cancel()
        pendingSave = nil

        isReloading = true
        defer { isReloading = false }

        settings = SettingsStore.load()
        bindings = ShortcutStore.load()
        layouts = LayoutStore.load().layouts
        launchAtLogin = LoginItem.isEnabled
        problems = []
        settingsDirty = false
        bindingsDirty = false
        layoutsDirty = false
        writtenSinceLoad = []
        refreshLoadProblems()
    }

    /// Re-reads only clean stores (called after the menu bar writes a file), keeping unsaved edits.
    /// Does not cancel the pending save or trigger one.
    func reloadClean() {
        isReloading = true
        defer { isReloading = false }

        if !settingsDirty {
            settings = SettingsStore.load()
            writtenSinceLoad.remove("settings")
        }
        if !bindingsDirty {
            bindings = ShortcutStore.load()
            writtenSinceLoad.remove("shortcuts")
        }
        if !layoutsDirty {
            layouts = LayoutStore.load().layouts
            writtenSinceLoad.remove("layouts")
        }
        refreshLoadProblems()
    }

    /// Collects the stores' last load errors, skipping stores written since then.
    private func refreshLoadProblems() {
        let entries: [(String, String?)] = [
            ("settings", SettingsStore.lastLoadError),
            ("shortcuts", ShortcutStore.lastLoadError),
            ("layouts", LayoutStore.lastLoadError),
        ]
        loadProblems = entries.compactMap { name, error in
            writtenSinceLoad.contains(name) ? nil : error
        }
    }

    private func scheduleSave() {
        guard !isReloading else { return }
        pendingSave?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.flushSave()
        }
        pendingSave = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.saveDelay, execute: item)
    }

    /// Writes pending changes now (window close, quit, tests). Writes only dirty stores, then
    /// validates and calls `onApply` if settings or shortcuts changed (layouts don't affect hotkeys).
    func flushSave() {
        // Runs even without a pending item: a failed write leaves the flag set so it is retried
        // on close or quit instead of losing the edit.
        pendingSave?.cancel()
        pendingSave = nil
        guard settingsDirty || bindingsDirty || layoutsDirty else { return }

        let shouldApply = settingsDirty || bindingsDirty
        var saveProblem: String?
        // Each store is tried separately; one that fails stays dirty.
        func write(_ dirty: inout Bool, _ name: String, _ save: () throws -> Void) {
            guard dirty else { return }
            do {
                try save()
                dirty = false
                writtenSinceLoad.insert(name)
            } catch {
                saveProblem = "Could not save: \(error.localizedDescription)"
            }
        }
        write(&settingsDirty, "settings") { try SettingsStore.save(settings.clamped()) }
        write(&bindingsDirty, "shortcuts") { try ShortcutStore.save(bindings) }
        write(&layoutsDirty, "layouts") { try LayoutStore.save(LayoutFile(layouts: layouts)) }
        refreshLoadProblems()

        validate()
        if let saveProblem {
            problems.append(saveProblem)
        }
        if shouldApply, let onApply {
            registrationFailures = onApply(settings.clamped(), bindings)
        }
    }

    /// Validates grid range, key format, duplicates, unknown actions and the HUD hotkey; never blocks
    /// saving. Rows are 1-based and messages start with "Shortcut N: …" or "HUD hotkey …" for matching.
    @discardableResult
    func validate() -> [String] {
        var found: [String] = []

        // GridSize clamps, but out-of-range input is reported instead of silently fixed.
        let gridRange = 1...24
        if !gridRange.contains(settings.gridCols) {
            found.append("Grid columns must be between 1 and 24 (currently \(settings.gridCols))")
        }
        if !gridRange.contains(settings.gridRows) {
            found.append("Grid rows must be between 1 and 24 (currently \(settings.gridRows))")
        }

        // First definition wins; later duplicates are problems. Empty keys mean unbound, not a problem.
        var seenCombos: [KeyCombo: Int] = [:] // combo → first row
        for (index, binding) in bindings.enumerated() {
            let row = index + 1
            if binding.keys.isEmpty {
                // unbound
            } else if let combo = KeyCombo(parsing: binding.keys) {
                // System-wide dangerous combos (e.g. ⌘Q, ⇧ alone) are saved but reported.
                if let reason = combo.globalShortcutProblem {
                    found.append("Shortcut \(row): \(reason)")
                }
                if let firstRow = seenCombos[combo] {
                    found.append("Shortcut \(row): '\(binding.keys)' is already used by shortcut \(firstRow)")
                } else {
                    seenCombos[combo] = row
                }
            } else {
                found.append("Shortcut \(row): invalid key format: '\(binding.keys)'")
            }
            if ActionCatalog.action(for: binding.action) == nil {
                found.append("Shortcut \(row): unknown action: '\(binding.action)'")
            }
        }

        // Carbon cannot register the same combo twice, so the HUD hotkey must not collide.
        if let hudCombo = KeyCombo(parsing: settings.hudHotkey) {
            if let reason = hudCombo.globalShortcutProblem {
                found.append("HUD hotkey: \(reason)")
            }
            if let row = seenCombos[hudCombo] {
                found.append("HUD hotkey '\(settings.hudHotkey)' collides with shortcut \(row)")
            }
        } else {
            found.append("HUD hotkey: invalid key format: '\(settings.hudHotkey)'")
        }

        if let loginItemProblem {
            found.append(loginItemProblem)
        }

        problems = found
        return found
    }

    // MARK: - Shortcuts

    /// Keys bound to the action (first match), or "".
    func keys(for actionID: String) -> String {
        bindings.first { $0.action == actionID }?.keys ?? ""
    }

    /// Updates the first matching row or appends one. Empty keys delete a preset row (presets are
    /// always listed); grid/unknown actions keep the row with empty keys for later recording.
    func setKeys(_ keys: String, for actionID: String) {
        if keys.isEmpty, Preset(rawValue: actionID) != nil {
            removeBinding(action: actionID)
            return
        }
        if let index = bindings.firstIndex(where: { $0.action == actionID }) {
            guard bindings[index].keys != keys else { return }
            bindings[index] = ShortcutBinding(keys: keys, action: actionID)
        } else {
            bindings.append(ShortcutBinding(keys: keys, action: actionID))
        }
    }

    /// Problem shown under the row, or nil. Order: format → dangerous combo → collision → Carbon failure.
    func problem(for actionID: String) -> String? {
        guard let binding = bindings.first(where: { $0.action == actionID }) else { return nil }
        if ActionCatalog.action(for: actionID) == nil { return "Unknown action" }
        guard !binding.keys.isEmpty else { return nil } // unbound is not a problem
        guard let combo = KeyCombo(parsing: binding.keys) else { return "Invalid key format" }
        if let reason = combo.globalShortcutProblem { return reason }

        if let hudCombo = KeyCombo(parsing: settings.hudHotkey), hudCombo == combo {
            return "Collides with Show Grid"
        }
        // Collisions are shown on both rows, wherever the user made the change.
        if let other = bindings.first(where: { $0.action != actionID && KeyCombo(parsing: $0.keys) == combo }) {
            return "Collides with \(ActionPresentation.name(for: other.action))"
        }
        return registrationFailures[actionID]
    }

    /// Problem for the HUD hotkey row, same order as `problem(for:)`.
    var hudHotkeyProblem: String? {
        guard let hudCombo = KeyCombo(parsing: settings.hudHotkey) else { return "Invalid key format" }
        if let reason = hudCombo.globalShortcutProblem { return reason }
        if let other = bindings.first(where: { KeyCombo(parsing: $0.keys) == hudCombo }) {
            return "Collides with \(ActionPresentation.name(for: other.action))"
        }
        return registrationFailures[Self.hudFailureKey]
    }

    /// HUD key in `registrationFailures`; cannot collide with action ids.
    static let hudFailureKey = "hud"

    /// Resets the group's presets to `ShortcutStore.defaults`; presets without a default are removed.
    func resetToDefaults(_ group: ShortcutGroup) {
        for preset in group.presets {
            let keys = ShortcutStore.defaults.first { $0.action == preset.id }?.keys ?? ""
            setKeys(keys, for: preset.id)
        }
    }

    /// Non-preset rows (grid:… and unknown ids) in file order.
    var savedSelections: [ShortcutBinding] {
        bindings.filter { Preset(rawValue: $0.action) == nil }
    }

    var lastGridSelection: GridAction? {
        lastGridSelectionProvider?()
    }

    /// Adds the last grid selection as an unbound row unless that action already exists.
    func addFromLastGridSelection() {
        guard let action = lastGridSelection else { return }
        guard !bindings.contains(where: { $0.action == action.id }) else { return }
        bindings.append(ShortcutBinding(keys: "", action: action.id))
    }

    /// Removes all rows for the action.
    func removeBinding(action: String) {
        let kept = bindings.filter { $0.action != action }
        guard kept.count != bindings.count else { return }
        bindings = kept
    }

    /// Applies the login item now. On failure (e.g. SMAppService rejects running from build/),
    /// reports the problem and reverts the toggle to the system value.
    func launchAtLoginDidChange() {
        do {
            try LoginItem.setEnabled(launchAtLogin)
            loginItemProblem = nil
        } catch {
            loginItemProblem = "Launch at login could not be changed: \(error.localizedDescription)"
            problems.append(loginItemProblem!)
            isApplyingLoginItem = true
            launchAtLogin = LoginItem.isEnabled
            isApplyingLoginItem = false
        }
    }

    // MARK: - Layouts

    /// Flushes pending changes first so a deleted layout does not come back from the file.
    func saveCurrentLayout() {
        flushSave()
        onSaveCurrentLayout?()
        isReloading = true
        layouts = LayoutStore.load().layouts
        isReloading = false
    }

    func restoreLayout(_ layout: Layout) {
        onRestoreLayout?(layout)
    }

    /// Only layouts saved for the current display set can be restored.
    func canRestore(_ layout: Layout) -> Bool {
        canRestore(layout, currentKey: DisplayConfigurationKey(displays: DisplayService.activeDisplays()))
    }

    /// List variant: `currentKey` is computed once instead of per row.
    func canRestore(_ layout: Layout, currentKey: DisplayConfigurationKey) -> Bool {
        layout.configuration == currentKey
    }

    func deleteLayout(at offsets: IndexSet) {
        layouts.remove(atOffsets: offsets)
    }

    /// An empty name resets to nil (title falls back to "Layout").
    func renameLayout(at index: Int, to name: String) {
        guard layouts.indices.contains(index) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let newName: String? = trimmed.isEmpty ? nil : trimmed
        guard layouts[index].name != newName else { return }
        layouts[index].name = newName
    }

    /// Display names; disconnected ones show as "Disconnected (<first 8 of UUID>)".
    func displayNames(for layout: Layout) -> [String] {
        displayNames(for: layout, activeDisplays: DisplayService.activeDisplays())
    }

    /// List variant: connected displays are read once.
    func displayNames(for layout: Layout, activeDisplays active: [Display]) -> [String] {
        layout.configuration.ids.map { uuid in
            active.first { $0.id.uuid == uuid }?.name ?? "Disconnected (\(uuid.prefix(8)))"
        }
    }

    static func title(for layout: Layout) -> String {
        layout.name ?? "Layout"
    }

    // MARK: - Export / import and reset

    /// Export file extension; the content is plain JSON.
    static let exportFileExtension = "parcelsettings"

    static var defaultExportFileName: String { "Parcel Settings.\(exportFileExtension)" }

    var configFolderURL: URL {
        SettingsStore.fileURL.deletingLastPathComponent()
    }

    /// Bundle format version; an older Parcel refuses newer files.
    static let exportFormatVersion = 1

    /// Export bundle: `{"version": 1, "settings": …, "shortcuts": […], "layouts": […]}`,
    /// encoded like the store files (dates ISO 8601).
    private struct ExportBundle: Codable {
        var version: Int
        var settings: AppSettings
        var shortcuts: [ShortcutBinding]
        var layouts: [Layout]
    }

    /// Reads only `version` first, so a newer file is rejected as "newer Parcel" rather than "corrupt".
    private struct ExportVersionProbe: Decodable {
        var version: Int
    }

    enum ImportError: LocalizedError {
        case newerVersion
        case unsupportedVersion(Int)

        var errorDescription: String? {
            switch self {
            case .newerVersion:
                return "This file was made by a newer Parcel."
            case .unsupportedVersion(let version):
                return "This file has an unsupported format version (\(version))."
            }
        }
    }

    /// Flushes pending saves first so the files and bundle match; writes atomically.
    func exportSettings(to url: URL) throws {
        flushSave()
        let bundle = ExportBundle(
            version: Self.exportFormatVersion,
            settings: settings.clamped(),
            shortcuts: bindings,
            layouts: layouts
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(bundle)
        try data.write(to: url, options: .atomic)
    }

    /// Replaces the three files with the bundle. Everything is decoded and version-checked before
    /// anything is written. Then the model reloads and hotkeys re-register. Login item is untouched.
    func importSettings(from url: URL) throws {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let version = try decoder.decode(ExportVersionProbe.self, from: data).version
        if version > Self.exportFormatVersion { throw ImportError.newerVersion }
        if version != Self.exportFormatVersion { throw ImportError.unsupportedVersion(version) }
        let bundle = try decoder.decode(ExportBundle.self, from: data)
        let importedSettings = bundle.settings.clamped()

        // If a write fails, restore previous contents (or delete files that did not exist) so the
        // three files are never left inconsistent.
        let urls = [SettingsStore.fileURL, ShortcutStore.fileURL, LayoutStore.fileURL]
        let previous = urls.map { try? Data(contentsOf: $0) }
        do {
            try SettingsStore.save(importedSettings)
            try ShortcutStore.save(bundle.shortcuts)
            try LayoutStore.save(LayoutFile(layouts: bundle.layouts))
        } catch {
            for (fileURL, old) in zip(urls, previous) {
                if let old {
                    try? old.write(to: fileURL, options: .atomic)
                } else {
                    try? FileManager.default.removeItem(at: fileURL)
                }
            }
            throw error
        }

        // reload cancels the pending save and clears dirty flags: imported values win.
        reload()
        validate()
        if let onApply {
            registrationFailures = onApply(settings.clamped(), bindings)
        }
    }

    /// Resets general settings and shortcuts, leaving layouts and the login item; written immediately.
    func resetToDefaults() {
        settings = .default
        bindings = ShortcutStore.defaults
        flushSave()
    }

    // MARK: - Other

    func showWelcome() {
        onShowWelcome?()
    }
}
