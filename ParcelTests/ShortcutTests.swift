import Carbon.HIToolbox
import XCTest
@testable import Parcel

/// File tests redirect to a temp directory via `ShortcutStore.fileURLOverride`; the real shortcuts.json is never touched.
final class ShortcutTests: XCTestCase {

    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParcelShortcutTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        ShortcutStore.fileURLOverride = tempDir.appendingPathComponent("sub/shortcuts.json")
    }

    override func tearDownWithError() throws {
        ShortcutStore.fileURLOverride = nil
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - KeyCombo parse

    func testParsesCtrlAltLeft() {
        let combo = KeyCombo(parsing: "ctrl+alt+left")
        XCTAssertEqual(combo?.keyCode, UInt32(kVK_LeftArrow))
        XCTAssertEqual(combo?.modifiers, UInt32(controlKey | optionKey))
    }

    func testParseIgnoresCaseAndSpaces() {
        let combo = KeyCombo(parsing: "Ctrl + Alt + Cmd + Right")
        XCTAssertEqual(combo?.keyCode, UInt32(kVK_RightArrow))
        XCTAssertEqual(combo?.modifiers, UInt32(controlKey | optionKey | cmdKey))
    }

    func testParsesModifierAliases() {
        let combo = KeyCombo(parsing: "opt+cmd+return")
        XCTAssertEqual(combo?.keyCode, UInt32(kVK_Return))
        XCTAssertEqual(combo?.modifiers, UInt32(optionKey | cmdKey))
    }

    func testBackspaceAndDeleteAreSameKey() {
        XCTAssertNotNil(KeyCombo(parsing: "ctrl+alt+backspace"))
        XCTAssertEqual(KeyCombo(parsing: "ctrl+alt+backspace"), KeyCombo(parsing: "ctrl+alt+delete"))
    }

    // MARK: - KeyCombo rejections

    func testRejectsBareKey() {
        XCTAssertNil(KeyCombo(parsing: "left"))
    }

    func testRejectsNoKey() {
        XCTAssertNil(KeyCombo(parsing: "ctrl+alt"))
    }

    func testRejectsTwoKeys() {
        XCTAssertNil(KeyCombo(parsing: "ctrl+alt+left+right"))
    }

    func testRejectsDuplicateModifier() {
        XCTAssertNil(KeyCombo(parsing: "ctrl+ctrl+a"))
    }

    func testRejectsUnknownKey() {
        XCTAssertNil(KeyCombo(parsing: "ctrl+alt+ß"))
    }

    // MARK: - KeyCombo description

    func testDescriptionRoundTripsDefaults() {
        for binding in ShortcutStore.defaults {
            guard let combo = KeyCombo(parsing: binding.keys) else {
                XCTFail("parse edilemedi: \(binding.keys)")
                continue
            }
            XCTAssertEqual(combo.description, binding.keys)
        }
    }

    func testDescriptionRoundTripsShiftCmdF12() {
        // Canonical order is ctrl+alt+cmd+shift: "shift+cmd+f12" is written as "cmd+shift+f12"
        // and that canonical text round-trips.
        let canonical = "cmd+shift+f12"
        XCTAssertEqual(KeyCombo(parsing: "shift+cmd+f12")?.description, canonical)
        XCTAssertEqual(KeyCombo(parsing: canonical)?.description, canonical)
        XCTAssertEqual(KeyCombo(parsing: "shift+cmd+f12"), KeyCombo(parsing: canonical))
    }

    func testDescriptionUsesCanonicalModifierOrder() {
        // Output is in ctrl+alt+cmd+shift order regardless of input order.
        XCTAssertEqual(KeyCombo(parsing: "shift+command+option+control+a")?.description, "ctrl+alt+cmd+shift+a")
        XCTAssertEqual(KeyCombo(parsing: "cmd+enter")?.description, "cmd+return")
        XCTAssertEqual(KeyCombo(parsing: "cmd+esc")?.description, "cmd+escape")
        XCTAssertEqual(KeyCombo(parsing: "cmd+delete")?.description, "cmd+backspace")
    }

    // MARK: - Defaults

    func testDefaultsAllParseAndAreUnique() {
        XCTAssertEqual(ShortcutStore.defaults.count, 17)
        var seen: Set<KeyCombo> = []
        for binding in ShortcutStore.defaults {
            guard let combo = KeyCombo(parsing: binding.keys) else {
                XCTFail("parse edilemedi: \(binding.keys)")
                continue
            }
            XCTAssertTrue(seen.insert(combo).inserted, "duplicate shortcut: \(binding.keys)")
        }
    }

    // MARK: - ShortcutStore load/save

    func testLoadCreatesDefaultsWhenMissing() throws {
        let url = ShortcutStore.fileURL
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        let loaded = ShortcutStore.load()

        XCTAssertEqual(loaded, ShortcutStore.defaults)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "load must create the file")

        let decoded = try JSONDecoder().decode([ShortcutBinding].self, from: Data(contentsOf: url))
        XCTAssertEqual(decoded, ShortcutStore.defaults)
    }

    func testSaveLoadRoundTripsCustomList() throws {
        let custom = [
            ShortcutBinding(keys: "ctrl+alt+1", action: "grid:6x4:r0-1:c3-5"),
            ShortcutBinding(keys: "shift+cmd+f12", action: "maximize"),
        ]
        try ShortcutStore.save(custom)
        XCTAssertEqual(ShortcutStore.load(), custom)

        // Pretty-printed + sorted keys: "action" comes before "keys".
        let text = try String(contentsOf: ShortcutStore.fileURL, encoding: .utf8)
        XCTAssertTrue(text.contains("\n"))
        let actionIndex = try XCTUnwrap(text.range(of: "\"action\"")).lowerBound
        let keysIndex = try XCTUnwrap(text.range(of: "\"keys\"")).lowerBound
        XCTAssertLessThan(actionIndex, keysIndex)
    }

    func testLoadReturnsDefaultsAndLeavesCorruptFileUntouched() throws {
        let url = ShortcutStore.fileURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let corrupt = "{ this is not json ["
        try corrupt.write(to: url, atomically: true, encoding: .utf8)

        XCTAssertEqual(ShortcutStore.load(), ShortcutStore.defaults)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), corrupt, "a corrupt file must not be overwritten")
    }

    // MARK: - ShortcutStore validate

    func testValidateDropsBadKeysKeepsOrderDropsDuplicates() {
        let input = [
            ShortcutBinding(keys: "ctrl+alt+left", action: "leftHalf"),
            ShortcutBinding(keys: "left", action: "broken"),
            ShortcutBinding(keys: "ctrl+alt+right", action: "rightHalf"),
            ShortcutBinding(keys: "Alt + Ctrl + Left", action: "duplicateOfFirst"),
            ShortcutBinding(keys: "ctrl+alt+up", action: "topHalf"),
        ]

        let valid = ShortcutStore.validate(input)

        XCTAssertEqual(valid.map(\.binding.action), ["leftHalf", "rightHalf", "topHalf"])
        XCTAssertEqual(valid.map(\.combo.description), ["ctrl+alt+left", "ctrl+alt+right", "ctrl+alt+up"])
    }

    func testMigrationDropsRemovedActions() {
        let input = [ShortcutBinding(keys: "ctrl+alt+left", action: "leftHalf"),
                     ShortcutBinding(keys: "ctrl+alt+backspace", action: "restore")]
        let out = ShortcutStore.migrate(input)
        XCTAssertEqual(out.map(\.action), ["leftHalf"])
        XCTAssertEqual(ShortcutStore.migrate([input[0]]), [input[0]])
    }

    // MARK: - Global shortcut safety and extended key table

    private func problem(_ text: String) throws -> String? {
        try XCTUnwrap(KeyCombo(parsing: text), "parse edilemedi: \(text)").globalShortcutProblem
    }

    func testGlobalShortcutProblem() throws {
        XCTAssertNotNil(try problem("cmd+q"))
        XCTAssertNil(try problem("cmd+shift+q"))
        XCTAssertNotNil(try problem("shift+a"))
        XCTAssertNil(try problem("ctrl+a"))
        XCTAssertNil(try problem("alt+left"))
        XCTAssertNil(try problem("cmd+f5"))
        XCTAssertNotNil(try problem("cmd+left"))
        XCTAssertNotNil(try problem("cmd+,"))
        XCTAssertNotNil(KeyCombo(keyCode: UInt32(kVK_ANSI_A), modifiers: 0).globalShortcutProblem)
    }

    func testParserDoesNotApplyGlobalShortcutRule() {
        // Legacy files must still load: the parser checks syntax only.
        XCTAssertNotNil(KeyCombo(parsing: "cmd+q"))
        XCTAssertNotNil(KeyCombo(parsing: "shift+a"))
    }

    func testExtendedKeyNamesRoundTrip() throws {
        for text in ["ctrl+alt+f13", "ctrl+alt+f20", "ctrl+alt+keypad0", "ctrl+alt+keypad9",
                     "ctrl+alt+keypadenter", "ctrl+alt+section"] {
            XCTAssertEqual(try XCTUnwrap(KeyCombo(parsing: text)).description, text)
        }
        XCTAssertEqual(KeyCombo(parsing: "ctrl+keypad5")?.keyCode, UInt32(kVK_ANSI_Keypad5))
        XCTAssertEqual(KeyCombo(parsing: "ctrl+section")?.keyCode, UInt32(kVK_ISO_Section))
    }

    func testKeyNameForUnknownKeyCodeIsNil() {
        XCTAssertNil(KeyCombo.keyName(for: 0xFF))
        XCTAssertNil(KeyCombo.keyName(for: UInt32(kVK_Function)))
        XCTAssertEqual(KeyCombo.keyName(for: UInt32(kVK_F13)), "f13")
    }
}
