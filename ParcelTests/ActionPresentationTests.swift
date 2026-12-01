import XCTest
@testable import Parcel

final class ActionPresentationTests: XCTestCase {

    func testEveryPresetHasNameAndSymbol() {
        for preset in Preset.allCases {
            XCTAssertFalse(preset.displayName.isEmpty, "\(preset) has an empty name")
            XCTAssertFalse(preset.symbolName.isEmpty, "\(preset) has an empty symbol")
            XCTAssertEqual(ActionPresentation.name(for: preset.id), preset.displayName)
            XCTAssertEqual(ActionPresentation.symbol(for: preset.id), preset.symbolName)
        }
    }

    func testAllPresetsFollowDeclarationOrder() {
        XCTAssertEqual(ActionPresentation.allPresets.map(\.id), Preset.allCases.map(\.id))
        XCTAssertEqual(ActionPresentation.allPresets.first?.name, "Left Half")
        XCTAssertEqual(ActionPresentation.allPresets.last?.name, "Previous Display")
    }

    func testGridNameIsOneBasedWithEnDashes() {
        XCTAssertEqual(ActionPresentation.name(for: "grid:6x4:r0-1:c3-5"), "Grid 6×4 · rows 1–2 · cols 4–6")
        XCTAssertEqual(ActionPresentation.symbol(for: "grid:6x4:r0-1:c3-5"), "square.grid.3x3")
    }

    func testUnknownIdFallsBack() {
        XCTAssertEqual(ActionPresentation.name(for: "bogus"), "bogus")
        XCTAssertEqual(ActionPresentation.symbol(for: "bogus"), "questionmark.square")
        // A malformed grid id also counts as unrecognized.
        XCTAssertEqual(ActionPresentation.name(for: "grid:6x4:r1-0:c3-5"), "grid:6x4:r1-0:c3-5")
    }
}
