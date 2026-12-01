import XCTest
@testable import Parcel

/// SettingsStore tests: use settings.json in a temp directory, never the real Application Support.
final class SettingsStoreTests: XCTestCase {
    private var tempDir: URL!
    private var fileURL: URL { tempDir.appendingPathComponent("settings.json") }

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParcelSettingsStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        SettingsStore.fileURLOverride = fileURL
    }

    override func tearDownWithError() throws {
        SettingsStore.fileURLOverride = nil
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testLoadCreatesDefaultFileWithNestedGridObject() throws {
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))

        let settings = SettingsStore.load()
        XCTAssertEqual(settings, .default)
        XCTAssertEqual(settings.gridSize, GridSize(rows: 4, cols: 6))

        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        let text = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(text.contains("\"grid\""), text)
        XCTAssertTrue(text.contains("\"cols\""), text)
        XCTAssertTrue(text.contains("\"rows\""), text)
        XCTAssertTrue(text.contains("\"autoRestoreLayouts\" : true"), text)
        // Raw field names must not leak into the JSON.
        XCTAssertFalse(text.contains("gridCols"), text)
    }

    func testSaveLoadRoundTrip() throws {
        let custom = AppSettings(gridCols: 8, gridRows: 6, autoRestoreLayouts: false)
        try SettingsStore.save(custom)
        XCTAssertEqual(SettingsStore.load(), custom)
        XCTAssertEqual(SettingsStore.load().gridSize, GridSize(rows: 6, cols: 8))
        XCTAssertFalse(SettingsStore.load().autoRestoreLayouts)
    }

    /// Older format (key missing) → autoRestoreLayouts defaults to true.
    func testOldFormatWithoutAutoRestoreKeyLoadsTrue() throws {
        let json = "{\"grid\": {\"cols\": 8, \"rows\": 6}}"
        try json.write(to: fileURL, atomically: true, encoding: .utf8)

        let settings = SettingsStore.load()
        XCTAssertTrue(settings.autoRestoreLayouts)
        XCTAssertEqual(settings.gridSize, GridSize(rows: 6, cols: 8))
    }

    func testCorruptJSONReturnsDefaultAndLeavesFileUntouched() throws {
        let corrupt = "{ this is not json"
        try corrupt.write(to: fileURL, atomically: true, encoding: .utf8)

        XCTAssertEqual(SettingsStore.load(), .default)

        let after = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertEqual(after, corrupt)
    }

    func testLastLoadErrorSetForCorruptFileAndClearedOnSuccess() throws {
        try "{ this is not json".write(to: fileURL, atomically: true, encoding: .utf8)
        _ = SettingsStore.load()
        XCTAssertEqual(SettingsStore.lastLoadError, "settings.json could not be read; defaults are in use.")

        try SettingsStore.save(.default)
        _ = SettingsStore.load()
        XCTAssertNil(SettingsStore.lastLoadError)
    }

    func testOutOfRangeValuesAreClamped() throws {
        let json = "{\"grid\": {\"cols\": 99, \"rows\": 0}}"
        try json.write(to: fileURL, atomically: true, encoding: .utf8)

        let settings = SettingsStore.load()
        XCTAssertEqual(settings.gridCols, 24)
        XCTAssertEqual(settings.gridRows, 1)
        XCTAssertEqual(settings.gridSize, GridSize(rows: 1, cols: 24))
    }

    /// Clamping must not affect the other field.
    func testClampPreservesAutoRestoreFlag() throws {
        let json = "{\"autoRestoreLayouts\": false, \"grid\": {\"cols\": 99, \"rows\": 0}}"
        try json.write(to: fileURL, atomically: true, encoding: .utf8)

        let settings = SettingsStore.load()
        XCTAssertFalse(settings.autoRestoreLayouts)
        XCTAssertEqual(settings.gridCols, 24)
    }

    // MARK: - hudHotkey

    func testDefaultFileContainsHUDHotkey() throws {
        let settings = SettingsStore.load()
        XCTAssertEqual(settings.hudHotkey, "cmd+shift+d")

        let text = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(text.contains("\"hudHotkey\" : \"cmd+shift+d\""), text)
    }

    func testHUDHotkeyRoundTrip() throws {
        let custom = AppSettings(gridCols: 6, gridRows: 4, autoRestoreLayouts: true, hudHotkey: "cmd+shift+g")
        try SettingsStore.save(custom)

        let loaded = SettingsStore.load()
        XCTAssertEqual(loaded, custom)
        XCTAssertEqual(loaded.hudHotkey, "cmd+shift+g")
    }

    /// Older file without the key → defaults to ⌘⇧D; clamping keeps the value.
    func testOldFormatWithoutHUDHotkeyLoadsDefault() throws {
        let json = "{\"autoRestoreLayouts\": false, \"grid\": {\"cols\": 99, \"rows\": 6}}"
        try json.write(to: fileURL, atomically: true, encoding: .utf8)

        let settings = SettingsStore.load()
        XCTAssertEqual(settings.hudHotkey, "cmd+shift+d")
        XCTAssertEqual(settings.gridCols, 24)
        XCTAssertFalse(settings.autoRestoreLayouts)
    }

    func testClampPreservesCustomHUDHotkey() throws {
        let json = "{\"grid\": {\"cols\": 0, \"rows\": 0}, \"hudHotkey\": \"ctrl+alt+space\"}"
        try json.write(to: fileURL, atomically: true, encoding: .utf8)

        let settings = SettingsStore.load()
        XCTAssertEqual(settings.hudHotkey, "ctrl+alt+space")
        XCTAssertEqual(settings.gridSize, GridSize(rows: 1, cols: 1))
    }
}
