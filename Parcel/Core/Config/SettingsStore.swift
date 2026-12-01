import Foundation

// ~/Library/Application Support/Parcel/settings.json
// {"autoRestoreLayouts": true, "grid": {"cols": 6, "rows": 4}, "hudHotkey": "cmd+shift+d"}

/// Grid values are nested under `grid` in JSON but flat in Swift.
struct AppSettings: Codable, Equatable {
    var gridCols: Int
    var gridRows: Int
    /// Restore the saved layout when the display configuration changes.
    var autoRestoreLayouts: Bool
    /// HUD toggle hotkey as KeyCombo text.
    var hudHotkey: String

    static let defaultHUDHotkey = "cmd+shift+d"

    static let `default` = AppSettings(gridCols: 6, gridRows: 4, autoRestoreLayouts: true)

    /// `GridSize.init` clamps to 1…24.
    var gridSize: GridSize { GridSize(rows: gridRows, cols: gridCols) }

    func clamped() -> AppSettings {
        let size = gridSize
        return AppSettings(
            gridCols: size.cols,
            gridRows: size.rows,
            autoRestoreLayouts: autoRestoreLayouts,
            hudHotkey: hudHotkey
        )
    }

    // MARK: - Codable

    private struct Grid: Codable {
        var cols: Int
        var rows: Int
    }

    private enum CodingKeys: String, CodingKey {
        case grid
        case autoRestoreLayouts
        case hudHotkey
    }

    init(gridCols: Int, gridRows: Int, autoRestoreLayouts: Bool = true, hudHotkey: String = AppSettings.defaultHUDHotkey) {
        self.gridCols = gridCols
        self.gridRows = gridRows
        self.autoRestoreLayouts = autoRestoreLayouts
        self.hudHotkey = hudHotkey
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let grid = try container.decode(Grid.self, forKey: .grid)
        self.gridCols = grid.cols
        self.gridRows = grid.rows
        // Older files may lack these keys.
        self.autoRestoreLayouts = try container.decodeIfPresent(Bool.self, forKey: .autoRestoreLayouts) ?? true
        self.hudHotkey = try container.decodeIfPresent(String.self, forKey: .hudHotkey) ?? Self.defaultHUDHotkey
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Grid(cols: gridCols, rows: gridRows), forKey: .grid)
        try container.encode(autoRestoreLayouts, forKey: .autoRestoreLayouts)
        try container.encode(hudHotkey, forKey: .hudHotkey)
    }
}

enum SettingsStore {
    /// Lets tests and render mode redirect to a temp file; nil in production.
    static var fileURLOverride: URL?

    /// Set when the last `load()` found the file but could not decode it; shown in Settings.
    static private(set) var lastLoadError: String?

    static var fileURL: URL {
        if let override = fileURLOverride { return override }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport
            .appendingPathComponent("Parcel", isDirectory: true)
            .appendingPathComponent("settings.json", isDirectory: false)
    }

    /// Writes defaults if the file is missing. Invalid JSON is logged and defaults are returned
    /// without touching the file, so hand edits are never lost.
    static func load() -> AppSettings {
        let url = fileURL

        guard FileManager.default.fileExists(atPath: url.path) else {
            // Written on first launch so the file exists for hand editing.
            do {
                try save(.default)
            } catch {
                NSLog("Parcel/SettingsStore: could not write default settings.json (%@): %@",
                      url.path, String(describing: error))
            }
            lastLoadError = nil
            return .default
        }

        do {
            let data = try Data(contentsOf: url)
            let decoded = try JSONDecoder().decode(AppSettings.self, from: data).clamped()
            lastLoadError = nil
            return decoded
        } catch {
            lastLoadError = "settings.json could not be read; defaults are in use."
            NSLog("Parcel/SettingsStore: settings.json could not be read, using defaults (%@): %@",
                  url.path, String(describing: error))
            return .default
        }
    }

    static func save(_ settings: AppSettings) throws {
        let url = fileURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try data.write(to: url, options: .atomic)
    }
}
