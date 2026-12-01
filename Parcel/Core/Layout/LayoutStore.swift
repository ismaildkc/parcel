import Foundation

// ~/Library/Application Support/Parcel/layouts.json, {"layouts": [...]}. Dates are ISO 8601 for readability.
enum LayoutStore {
    /// Lets tests point at a temporary file; nil in production.
    static var fileURLOverride: URL?

    /// Set when the last `load()` found the file but could not decode it; shown in Settings.
    static private(set) var lastLoadError: String?

    static var fileURL: URL {
        if let override = fileURLOverride { return override }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport
            .appendingPathComponent("Parcel", isDirectory: true)
            .appendingPathComponent("layouts.json", isDirectory: false)
    }

    /// Writes an empty file if missing. Broken JSON is logged and treated as `.empty` without
    /// touching the file, so hand edits are not lost.
    static func load() -> LayoutFile {
        let url = fileURL

        guard FileManager.default.fileExists(atPath: url.path) else {
            do {
                try save(.empty)
            } catch {
                NSLog("Parcel/LayoutStore: could not write empty layouts.json (%@): %@",
                      url.path, String(describing: error))
            }
            lastLoadError = nil
            return .empty
        }

        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode(LayoutFile.self, from: data)
            lastLoadError = nil
            return decoded
        } catch {
            lastLoadError = "layouts.json could not be read; saved layouts are not shown."
            NSLog("Parcel/LayoutStore: could not read layouts.json, treating as empty (%@): %@",
                  url.path, String(describing: error))
            return .empty
        }
    }

    static func save(_ file: LayoutFile) throws {
        let url = fileURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(file)
        try data.write(to: url, options: .atomic)
    }

    /// Replaces the layout for the same configuration in place, or appends it, then saves.
    /// A nil name keeps the existing one, since "Save Layout" from the menu has no name to give.
    static func upsert(_ layout: Layout) throws {
        var file = load()
        if let index = file.layouts.firstIndex(where: { $0.configuration == layout.configuration }) {
            var merged = layout
            if merged.name == nil { merged.name = file.layouts[index].name }
            file.layouts[index] = merged
        } else {
            file.layouts.append(layout)
        }
        try save(file)
    }
}
