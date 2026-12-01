import Foundation

/// Identity of the current set of displays: sorted UUIDs, so plug-in order does not matter.
struct DisplayConfigurationKey: Hashable, Codable, Equatable {
    let ids: [String]

    init(ids: [String]) {
        self.ids = ids.sorted()
    }

    init(displays: [Display]) {
        self.init(ids: displays.map { $0.id.uuid })
    }

    /// First 8 chars of each UUID, for logs and menus.
    var string: String {
        ids.map { String($0.prefix(8)) }.joined(separator: "+")
    }
}

/// Saved place of a window. Position and size are fractions (0…1) of the display's visibleFrame.
struct WindowPlacement: Codable, Equatable {
    let bundleID: String
    /// Used for matching; may be empty.
    let title: String
    /// Display UUID.
    let display: String
    let x: Double
    let y: Double
    let width: Double
    let height: Double
}

struct Layout: Codable, Equatable {
    var configuration: DisplayConfigurationKey
    var savedAt: Date
    var windows: [WindowPlacement]
    /// User-given name; nil shows "Layout". Written to the file only when set.
    var name: String?

    init(configuration: DisplayConfigurationKey, savedAt: Date, windows: [WindowPlacement], name: String? = nil) {
        self.configuration = configuration
        self.savedAt = savedAt
        self.windows = windows
        self.name = name
    }

    // Older files lack `name`, so it is decoded with decodeIfPresent.
    private enum CodingKeys: String, CodingKey { case configuration, savedAt, windows, name }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configuration = try c.decode(DisplayConfigurationKey.self, forKey: .configuration)
        savedAt = try c.decode(Date.self, forKey: .savedAt)
        windows = try c.decode([WindowPlacement].self, forKey: .windows)
        name = try c.decodeIfPresent(String.self, forKey: .name)
    }
}

/// Root of layouts.json. A legacy `"rules"` key is ignored and dropped on the next save.
struct LayoutFile: Codable, Equatable {
    var layouts: [Layout]

    static let empty = LayoutFile(layouts: [])
}
