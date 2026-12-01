import XCTest
@testable import Parcel

/// LayoutStore tests: use layouts.json in a temp directory, never the real Application Support.
final class LayoutStoreTests: XCTestCase {
    private var tempDir: URL!
    private var fileURL: URL { tempDir.appendingPathComponent("layouts.json") }

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParcelLayoutStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        LayoutStore.fileURLOverride = fileURL
    }

    override func tearDownWithError() throws {
        LayoutStore.fileURLOverride = nil
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Helpers

    private let uuidA = "A1F0C3D4-0000-0000-0000-000000000001"
    private let uuidB = "37D8E5F6-0000-0000-0000-000000000002"

    private func makeLayout(ids: [String], savedAt: Date = Date(), tag: String = "") -> Layout {
        Layout(
            configuration: DisplayConfigurationKey(ids: ids),
            savedAt: savedAt,
            windows: [
                WindowPlacement(bundleID: "com.apple.Safari" + tag, title: "Safari", display: ids[0],
                                x: 0, y: 0, width: 0.5, height: 1),
                WindowPlacement(bundleID: "com.apple.Terminal" + tag, title: "", display: ids[0],
                                x: 0.5, y: 0, width: 0.5, height: 1),
            ]
        )
    }

    // MARK: - DisplayConfigurationKey

    func testKeySortsIDsAndStringUsesPrefixes() {
        let key = DisplayConfigurationKey(ids: [uuidA, uuidB])
        let reversed = DisplayConfigurationKey(ids: [uuidB, uuidA])
        XCTAssertEqual(key, reversed)
        XCTAssertEqual(key.hashValue, reversed.hashValue)
        // Sorted: "37D8…" < "A1F0…"
        XCTAssertEqual(key.ids, [uuidB, uuidA])
        XCTAssertEqual(key.string, "37D8E5F6+A1F0C3D4")
    }

    // MARK: - load / save

    func testLoadCreatesEmptyFile() throws {
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))

        XCTAssertEqual(LayoutStore.load(), .empty)

        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        let text = try String(contentsOf: fileURL, encoding: .utf8)
        // Whitespace-insensitive comparison: pretty-printed, but keys are stable.
        let compact = text.filter { !$0.isWhitespace }
        XCTAssertEqual(compact, "{\"layouts\":[]}", text)
    }

    func testSaveLoadRoundTrip() throws {
        let savedAt = Date()
        let layout = makeLayout(ids: [uuidA, uuidB], savedAt: savedAt)
        let file = LayoutFile(layouts: [layout])

        try LayoutStore.save(file)
        let loaded = LayoutStore.load()

        XCTAssertEqual(loaded.layouts.count, 1)
        XCTAssertEqual(loaded.layouts[0].configuration, layout.configuration)
        XCTAssertEqual(loaded.layouts[0].windows, layout.windows)
        // ISO 8601 has second precision; accept within 1 s.
        XCTAssertEqual(loaded.layouts[0].savedAt.timeIntervalSince1970,
                       savedAt.timeIntervalSince1970, accuracy: 1)

        let text = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(text.contains("\"savedAt\" : \""), text) // date is a string, not a number
    }

    /// A legacy `"rules"` array still loads; the key is dropped on the next save.
    func testLegacyRulesKeyIsIgnoredAndDroppedOnSave() throws {
        let legacy = """
        {
          "layouts" : [],
          "rules" : [
            { "bundleID" : "com.operasoftware.Opera", "display" : "primary", "action" : "maximize" }
          ]
        }
        """
        try legacy.write(to: fileURL, atomically: true, encoding: .utf8)

        let loaded = LayoutStore.load()
        XCTAssertEqual(loaded, .empty)

        try LayoutStore.save(loaded)
        let text = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertFalse(text.contains("\"rules\""), text)
    }

    func testCorruptJSONReturnsEmptyAndLeavesFileUntouched() throws {
        let corrupt = "{ \"layouts\": [ this is not json"
        try corrupt.write(to: fileURL, atomically: true, encoding: .utf8)

        XCTAssertEqual(LayoutStore.load(), .empty)

        let after = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertEqual(after, corrupt)
    }

    // MARK: - upsert

    func testUpsertReplacesSameConfigurationAndAppendsDifferent() throws {
        let first = makeLayout(ids: [uuidA, uuidB], tag: ".v1")
        try LayoutStore.upsert(first)
        XCTAssertEqual(LayoutStore.load().layouts.count, 1)

        // Same configuration (UUIDs in reverse order) → replaced, count unchanged.
        let replacement = makeLayout(ids: [uuidB, uuidA], tag: ".v2")
        try LayoutStore.upsert(replacement)
        var loaded = LayoutStore.load()
        XCTAssertEqual(loaded.layouts.count, 1)
        XCTAssertEqual(loaded.layouts[0].windows, replacement.windows)

        // Different configuration → appended, existing order kept.
        let single = makeLayout(ids: [uuidA], tag: ".single")
        try LayoutStore.upsert(single)
        loaded = LayoutStore.load()
        XCTAssertEqual(loaded.layouts.count, 2)
        XCTAssertEqual(loaded.layouts[0].configuration, replacement.configuration)
        XCTAssertEqual(loaded.layouts[1].configuration, single.configuration)
        XCTAssertEqual(loaded.layouts[1].windows, single.windows)
    }

    // MARK: - name

    /// `name` is written only when non-empty and reads as nil when absent; an unnamed upsert keeps the old name.
    func testNameRoundTripAndUpsertKeepsExistingName() throws {
        var named = makeLayout(ids: [uuidA], tag: ".v1")
        named.name = "Desk"
        let unnamed = makeLayout(ids: [uuidB], tag: ".v1")
        try LayoutStore.save(LayoutFile(layouts: [named, unnamed]))

        let text = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "\"name\"").count - 1, 1, "name must be written exactly once:\n\(text)")

        var loaded = LayoutStore.load()
        XCTAssertEqual(loaded.layouts.map(\.name), ["Desk", nil])

        // Unnamed re-save ("Save Layout" from the menu): windows update, name is kept.
        let resaved = makeLayout(ids: [uuidA], tag: ".v2")
        try LayoutStore.upsert(resaved)
        loaded = LayoutStore.load()
        XCTAssertEqual(loaded.layouts[0].name, "Desk")
        XCTAssertEqual(loaded.layouts[0].windows, resaved.windows)

        var renamed = makeLayout(ids: [uuidA], tag: ".v3")
        renamed.name = "Home"
        try LayoutStore.upsert(renamed)
        XCTAssertEqual(LayoutStore.load().layouts[0].name, "Home")
    }
}
