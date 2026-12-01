import XCTest
@testable import Parcel

/// Assumes a 1920x1080 main display (only the height is used).
final class WindowServiceTests: XCTestCase {
    private let screenHeight: CGFloat = 1080

    func testToAXBottomLeftRect() {
        // A window at the bottom-left in AppKit gets a large AX y, near the bottom edge.
        let ax = WindowService.toAX(NSRect(x: 0, y: 0, width: 100, height: 50), primaryScreenHeight: screenHeight)
        XCTAssertEqual(ax, CGRect(x: 0, y: 1030, width: 100, height: 50))
    }

    func testToAXTopLeftRect() {
        // A window flush with the top (maxY = 1080) has AX y = 0.
        let ax = WindowService.toAX(NSRect(x: 0, y: 1030, width: 100, height: 50), primaryScreenHeight: screenHeight)
        XCTAssertEqual(ax, CGRect(x: 0, y: 0, width: 100, height: 50))
    }

    func testFromAXTopLeftRect() {
        let appKit = WindowService.fromAX(CGRect(x: 0, y: 0, width: 100, height: 50), primaryScreenHeight: screenHeight)
        XCTAssertEqual(appKit, NSRect(x: 0, y: 1030, width: 100, height: 50))
    }

    func testFromAXNegativeYMapsAbovePrimary() {
        // A window on a monitor ABOVE the main display gets a negative AX y.
        // AX y = -200, height 100 → top edge 200px above the main display;
        // AppKit bottom edge = 1080 + 200 - 100 = 1180.
        let appKit = WindowService.fromAX(CGRect(x: 300, y: -200, width: 400, height: 100), primaryScreenHeight: screenHeight)
        XCTAssertEqual(appKit, NSRect(x: 300, y: 1180, width: 400, height: 100))
    }

    func testRoundTripPreservesRects() {
        let rects: [NSRect] = [
            NSRect(x: 0, y: 0, width: 100, height: 50),
            NSRect(x: 123, y: 456, width: 789, height: 321),
            // Second monitor left of the main display: negative x.
            NSRect(x: -1920, y: 100, width: 800, height: 600),
            // Monitor above the main display: y exceeds the main display height.
            NSRect(x: 200, y: 1500, width: 640, height: 480),
            // Both left and above, fractional values.
            NSRect(x: -500.5, y: 1200.25, width: 300.75, height: 200.5),
        ]
        for rect in rects {
            let back = WindowService.fromAX(
                WindowService.toAX(rect, primaryScreenHeight: screenHeight),
                primaryScreenHeight: screenHeight
            )
            XCTAssertEqual(back, rect, "Round trip failed for \(rect)")
        }
    }

    func testToAXPreservesXAndSize() {
        let rect = NSRect(x: -1920, y: 1500, width: 640, height: 480)
        let ax = WindowService.toAX(rect, primaryScreenHeight: screenHeight)
        XCTAssertEqual(ax.minX, rect.minX)
        XCTAssertEqual(ax.width, rect.width)
        XCTAssertEqual(ax.height, rect.height)
        // Top edge is 1980 - 1080 = 900px above the main display's top → AX y = -900.
        XCTAssertEqual(ax.minY, -900)
    }

    // MARK: - framesMatch

    func testFramesMatchWithinTolerance() {
        let a = NSRect(x: 100, y: 200, width: 800, height: 600)
        // Each edge off by at most 1pt (left -1, bottom +0.5, right +1, top -1).
        let b = NSRect(x: 99, y: 200.5, width: 802, height: 598.5)
        XCTAssertTrue(WindowService.framesMatch(a, b))
        XCTAssertTrue(WindowService.framesMatch(a, a))
    }

    func testFramesMatchRejectsOneEdgeOffByMoreThanTolerance() {
        let a = NSRect(x: 100, y: 200, width: 800, height: 600)
        // Only the right edge is 1.5pt off; other edges exact.
        let b = NSRect(x: 100, y: 200, width: 801.5, height: 600)
        XCTAssertFalse(WindowService.framesMatch(a, b))
        // The same difference passes with a wider tolerance.
        XCTAssertTrue(WindowService.framesMatch(a, b, tolerance: 2))
    }

    // MARK: - candidates

    func testCandidatesFiltersAndKeepsOrder() {
        let display = NSRect(x: 0, y: 0, width: 1920, height: 1080)
        let ownPid: pid_t = 999

        let keep1 = WindowService.CGEntry(pid: 10, layer: 0, frame: NSRect(x: 100, y: 100, width: 800, height: 600))
        let own = WindowService.CGEntry(pid: ownPid, layer: 0, frame: NSRect(x: 0, y: 0, width: 1920, height: 1080))
        let menuLayer = WindowService.CGEntry(pid: 11, layer: 25, frame: NSRect(x: 0, y: 1056, width: 1920, height: 24))
        let tiny = WindowService.CGEntry(pid: 12, layer: 0, frame: NSRect(x: 300, y: 300, width: 200, height: 49))
        let tinyWidth = WindowService.CGEntry(pid: 12, layer: 0, frame: NSRect(x: 300, y: 300, width: 49, height: 200))
        // Entirely on a second monitor left of the main display.
        let offDisplay = WindowService.CGEntry(pid: 13, layer: 0, frame: NSRect(x: -1500, y: 100, width: 800, height: 600))
        // A window partly off-screen still intersects the display and is kept.
        let keep2 = WindowService.CGEntry(pid: 14, layer: 0, frame: NSRect(x: 1700, y: 900, width: 800, height: 600))
        let keep3 = WindowService.CGEntry(pid: 10, layer: 0, frame: NSRect(x: 50, y: 50, width: 400, height: 300))

        let result = WindowService.candidates(
            from: [keep1, own, menuLayer, tiny, tinyWidth, offDisplay, keep2, keep3],
            displayFrame: display,
            ownPid: ownPid
        )
        XCTAssertEqual(result, [keep1, keep2, keep3])
    }

    func testCandidatesEmptyInputGivesEmptyOutput() {
        let result = WindowService.candidates(from: [], displayFrame: NSRect(x: 0, y: 0, width: 100, height: 100), ownPid: 1)
        XCTAssertTrue(result.isEmpty)
    }
}
