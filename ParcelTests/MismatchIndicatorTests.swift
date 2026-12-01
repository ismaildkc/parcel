import XCTest
@testable import Parcel

/// `isMismatch` is pure.
/// Tolerance is 2pt: exactly 2pt is not a mismatch, more than 2pt is.
final class MismatchIndicatorTests: XCTestCase {

    private let base = NSRect(x: 100, y: 200, width: 640, height: 480)

    func testEqualRectsAreNotMismatch() {
        XCTAssertFalse(MismatchIndicator.isMismatch(requested: base, actual: base))
    }

    func testWidthWithinToleranceIsNotMismatch() {
        var actual = base
        actual.size.width += 1
        XCTAssertFalse(MismatchIndicator.isMismatch(requested: base, actual: actual))
    }

    func testHeightBeyondToleranceIsMismatch() {
        var actual = base
        actual.size.height += 3
        XCTAssertTrue(MismatchIndicator.isMismatch(requested: base, actual: actual))
    }

    func testOriginBeyondToleranceIsMismatch() {
        var actual = base
        actual.origin.x += 2.5
        XCTAssertTrue(MismatchIndicator.isMismatch(requested: base, actual: actual))
    }

    func testShowIfMismatchedWithEqualRectsDoesNothing() {
        // The window cannot be observed; only verifies the call returns quietly (no crash).
        let indicator = MismatchIndicator()
        indicator.showIfMismatched(requested: base, actual: base)
    }
}
