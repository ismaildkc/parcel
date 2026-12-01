import Foundation

// ~/Library/Application Support/Parcel/shortcuts.json
// [{"keys": "ctrl+alt+left", "action": "leftHalf"}, …]
// A bad entry is logged and skipped at registration time; it does not invalidate the file.

struct ShortcutBinding: Codable, Equatable {
    let keys: String
    let action: String
}

enum ShortcutStore {
    /// Lets tests point at a temporary file; nil in production.
    static var fileURLOverride: URL?

    /// Set when the last `load()` found the file but could not decode it; shown in Settings.
    static private(set) var lastLoadError: String?

    static var fileURL: URL {
        if let override = fileURLOverride { return override }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport
            .appendingPathComponent("Parcel", isDirectory: true)
            .appendingPathComponent("shortcuts.json", isDirectory: false)
    }

    /// Rectangle-style defaults. The HUD hotkey lives in settings.json.
    static let defaults: [ShortcutBinding] = [
        ShortcutBinding(keys: "ctrl+alt+left", action: "leftHalf"),
        ShortcutBinding(keys: "ctrl+alt+right", action: "rightHalf"),
        ShortcutBinding(keys: "ctrl+alt+up", action: "topHalf"),
        ShortcutBinding(keys: "ctrl+alt+down", action: "bottomHalf"),
        ShortcutBinding(keys: "ctrl+alt+return", action: "maximize"),
        ShortcutBinding(keys: "ctrl+alt+c", action: "center"),
        ShortcutBinding(keys: "ctrl+alt+d", action: "leftThird"),
        ShortcutBinding(keys: "ctrl+alt+f", action: "centerThird"),
        ShortcutBinding(keys: "ctrl+alt+g", action: "rightThird"),
        ShortcutBinding(keys: "ctrl+alt+e", action: "leftTwoThirds"),
        ShortcutBinding(keys: "ctrl+alt+t", action: "rightTwoThirds"),
        ShortcutBinding(keys: "ctrl+alt+u", action: "topLeft"),
        ShortcutBinding(keys: "ctrl+alt+i", action: "topRight"),
        ShortcutBinding(keys: "ctrl+alt+j", action: "bottomLeft"),
        ShortcutBinding(keys: "ctrl+alt+k", action: "bottomRight"),
        ShortcutBinding(keys: "ctrl+alt+cmd+right", action: "nextDisplay"),
        ShortcutBinding(keys: "ctrl+alt+cmd+left", action: "previousDisplay"),
    ]

    /// Reads the file. Writes and returns defaults if missing; returns defaults (file untouched) if the JSON is broken.
    static func load() -> [ShortcutBinding] {
        let url = fileURL

        guard FileManager.default.fileExists(atPath: url.path) else {
            // First launch: write defaults so the user can find and edit the file.
            do {
                try save(defaults)
            } catch {
                NSLog("Parcel/ShortcutStore: could not write default shortcuts.json (%@): %@",
                      url.path, String(describing: error))
            }
            lastLoadError = nil
            return defaults
        }

        do {
            let data = try Data(contentsOf: url)
            let decoded = try JSONDecoder().decode([ShortcutBinding].self, from: data)
            lastLoadError = nil
            return migrate(decoded)
        } catch {
            lastLoadError = "shortcuts.json could not be read; defaults are in use."
            // Leave the file alone so hand edits are not lost; Reload picks up the fix.
            NSLog("Parcel/ShortcutStore: could not read shortcuts.json, using defaults (%@): %@",
                  url.path, String(describing: error))
            return defaults
        }
    }

    /// Retired actions that may linger in existing files; dropped on load.
    static let removedActions: Set<String> = ["restore"]

    /// Drops removed actions and rewrites the file if anything was dropped.
    static func migrate(_ bindings: [ShortcutBinding]) -> [ShortcutBinding] {
        let kept = bindings.filter { !removedActions.contains($0.action) }
        guard kept.count != bindings.count else { return bindings }
        NSLog("Parcel/ShortcutStore: removed %d entries with retired actions", bindings.count - kept.count)
        do { try save(kept) } catch {
            NSLog("Parcel/ShortcutStore: could not write cleaned shortcuts.json: %@", String(describing: error))
        }
        return kept
    }

    static func save(_ bindings: [ShortcutBinding]) throws {
        let url = fileURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(bindings)
        try data.write(to: url, options: .atomic)
    }

    /// Bindings ready to register, in order. Unparseable keys and duplicate combos (first wins)
    /// are logged and dropped. Action names are not checked here.
    static func validate(_ bindings: [ShortcutBinding]) -> [(binding: ShortcutBinding, combo: KeyCombo)] {
        var seen: Set<KeyCombo> = []
        var result: [(binding: ShortcutBinding, combo: KeyCombo)] = []

        for binding in bindings {
            guard let combo = KeyCombo(parsing: binding.keys) else {
                NSLog("Parcel/ShortcutStore: skipped unrecognized shortcut: \"%@\" (%@)",
                      binding.keys, binding.action)
                continue
            }
            guard seen.insert(combo).inserted else {
                NSLog("Parcel/ShortcutStore: skipped duplicate shortcut: \"%@\" (%@); first definition wins.",
                      binding.keys, binding.action)
                continue
            }
            result.append((binding: binding, combo: combo))
        }
        return result
    }
}
