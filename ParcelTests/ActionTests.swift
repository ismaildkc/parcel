import XCTest
@testable import Parcel

/// Runs in the app host because `Display` wraps an NSScreen.
/// AppKit coordinates: "top" = higher y.
final class ActionTests: XCTestCase {

    // MARK: - Helpers

    private let vf = NSRect(x: 0, y: 0, width: 1000, height: 700)

    private func makeDisplay(id: String = "A", frame: NSRect? = nil, visibleFrame: NSRect? = nil) -> Display {
        let visible = visibleFrame ?? vf
        return Display(
            id: DisplayID(uuid: id),
            screen: NSScreen.screens.first!,
            name: "Test",
            frame: frame ?? visible,
            visibleFrame: visible,
            isPrimary: id == "A"
        )
    }

    private func context(window: NSRect = NSRect(x: 10, y: 10, width: 400, height: 300),
                         display: Display? = nil,
                         displays: [Display]? = nil,
                         last: ActionResult? = nil) -> ActionContext {
        let d = display ?? makeDisplay()
        return ActionContext(window: window, display: d, displays: displays ?? [d], lastResult: last)
    }

    // MARK: - leftHalf cycle

    func testLeftHalfCyclesThroughVariantsWhileWindowStaysPut() {
        let first = Preset.leftHalf.resolve(context())!
        XCTAssertEqual(first.frame, NSRect(x: 0, y: 0, width: 500, height: 700))
        XCTAssertEqual(first.cycleIndex, 0)

        // Window is still at the placed frame → 2/3 (1000 × 2/3 = 666.67 → 667).
        let second = Preset.leftHalf.resolve(context(window: first.frame, last: first))!
        XCTAssertEqual(second.frame, NSRect(x: 0, y: 0, width: 667, height: 700))
        XCTAssertEqual(second.cycleIndex, 1)

        let third = Preset.leftHalf.resolve(context(window: second.frame, last: second))!
        XCTAssertEqual(third.frame.width, 333)
        XCTAssertEqual(third.cycleIndex, 2)

        // Fourth press wraps around.
        let fourth = Preset.leftHalf.resolve(context(window: third.frame, last: third))!
        XCTAssertEqual(fourth.frame.width, 500)
        XCTAssertEqual(fourth.cycleIndex, 0)
    }

    func testLeftHalfRestartsWhenWindowMoved() {
        let first = Preset.leftHalf.resolve(context())!
        let moved = NSRect(x: 120, y: 40, width: 500, height: 700)
        let again = Preset.leftHalf.resolve(context(window: moved, last: first))!
        XCTAssertEqual(again.cycleIndex, 0)
        XCTAssertEqual(again.frame, first.frame)
    }

    func testCycleToleratesTwoPointDrift() {
        // Apps may nudge the frame by 1-2pt; within ±2pt it still counts as the same place.
        let first = Preset.leftHalf.resolve(context())!
        let drifted = first.frame.insetBy(dx: 1, dy: 2)
        let second = Preset.leftHalf.resolve(context(window: drifted, last: first))!
        XCTAssertEqual(second.cycleIndex, 1)

        let tooFar = first.frame.insetBy(dx: 3, dy: 0)
        let reset = Preset.leftHalf.resolve(context(window: tooFar, last: first))!
        XCTAssertEqual(reset.cycleIndex, 0)
    }

    func testCycleIgnoresLastResultOfDifferentAction() {
        let right = Preset.rightHalf.resolve(context())!
        let left = Preset.leftHalf.resolve(context(window: right.frame, last: right))!
        XCTAssertEqual(left.cycleIndex, 0)
    }

    // MARK: - Shared edges

    func testRightHalfTwoThirdsSharesEdgeWithLeftThird() {
        let leftThird = Preset.leftThird.resolve(context())!
        XCTAssertEqual(leftThird.frame.width, 333)

        let rightTwoThirds = Preset.rightTwoThirds.resolve(context())!
        XCTAssertEqual(rightTwoThirds.frame.minX, 333)
        XCTAssertEqual(leftThird.frame.maxX, rightTwoThirds.frame.minX)

        // The 2/3 variant of rightHalf must land on the same edge.
        let rh0 = Preset.rightHalf.resolve(context())!
        let rh1 = Preset.rightHalf.resolve(context(window: rh0.frame, last: rh0))!
        XCTAssertEqual(rh1.cycleIndex, 1)
        XCTAssertEqual(rh1.frame.minX, leftThird.frame.maxX)
        XCTAssertEqual(rh1.frame.maxX, 1000)
    }

    func testThirdsTileWithoutGap() {
        let l = Preset.leftThird.resolve(context())!.frame
        let c = Preset.centerThird.resolve(context())!.frame
        let r = Preset.rightThird.resolve(context())!.frame
        XCTAssertEqual(l.maxX, c.minX)
        XCTAssertEqual(c.maxX, r.minX)
        XCTAssertEqual(l.union(c).union(r), vf)

        let l23 = Preset.leftTwoThirds.resolve(context())!.frame
        XCTAssertEqual(l23.maxX, r.minX)
    }

    // MARK: - Vertical halves and quarters (top = higher y)

    func testTopHalfIsHighY() {
        let top = Preset.topHalf.resolve(context())!.frame
        XCTAssertEqual(top, NSRect(x: 0, y: 350, width: 1000, height: 350))

        let bottom = Preset.bottomHalf.resolve(context())!.frame
        XCTAssertEqual(bottom, NSRect(x: 0, y: 0, width: 1000, height: 350))
        XCTAssertEqual(top.minY, bottom.maxY)
    }

    func testQuarters() {
        XCTAssertEqual(Preset.bottomLeft.resolve(context())!.frame, NSRect(x: 0, y: 0, width: 500, height: 350))
        XCTAssertEqual(Preset.topRight.resolve(context())!.frame, NSRect(x: 500, y: 350, width: 500, height: 350))
        XCTAssertEqual(Preset.topLeft.resolve(context())!.frame, NSRect(x: 0, y: 350, width: 500, height: 350))
        XCTAssertEqual(Preset.bottomRight.resolve(context())!.frame, NSRect(x: 500, y: 0, width: 500, height: 350))
    }

    func testTopHalfCyclesVertically() {
        let first = Preset.topHalf.resolve(context())!
        let second = Preset.topHalf.resolve(context(window: first.frame, last: first))!
        // 2/3 height: 700 × 2/3 = 466.67 → 467; top-aligned → y = 233.
        XCTAssertEqual(second.cycleIndex, 1)
        XCTAssertEqual(second.frame, NSRect(x: 0, y: 233, width: 1000, height: 467))
    }

    // MARK: - maximize / almostMaximize / center

    func testMaximizeIsVisibleFrame() {
        XCTAssertEqual(Preset.maximize.resolve(context())!.frame, vf)
    }

    func testAlmostMaximizeInsetsFivePercent() {
        let frame = Preset.almostMaximize.resolve(context())!.frame
        XCTAssertEqual(frame, NSRect(x: 50, y: 35, width: 900, height: 630))
    }

    func testCenterKeepsSize() {
        let frame = Preset.center.resolve(context(window: NSRect(x: 5, y: 5, width: 400, height: 300)))!.frame
        XCTAssertEqual(frame, NSRect(x: 300, y: 200, width: 400, height: 300))
    }

    func testCenterClampsOversizedWindow() {
        let frame = Preset.center.resolve(context(window: NSRect(x: -50, y: -50, width: 3000, height: 2000)))!.frame
        XCTAssertEqual(frame, vf)
    }

    func testCenterRespectsVisibleFrameOrigin() {
        // Left monitor (negative x) with menu bar/Dock insets.
        let d = makeDisplay(id: "L", visibleFrame: NSRect(x: -1920, y: 37, width: 1920, height: 1043))
        let frame = Preset.center.resolve(context(window: NSRect(x: 0, y: 0, width: 400, height: 300), display: d))!.frame
        XCTAssertEqual(frame.midX, -960)
        XCTAssertEqual(frame.size, NSSize(width: 400, height: 300))
        XCTAssertTrue(d.visibleFrame.contains(frame))
    }

    // MARK: - nextDisplay / previousDisplay

    private var displayA: Display { makeDisplay(id: "A", visibleFrame: NSRect(x: 0, y: 0, width: 1000, height: 700)) }
    private var displayB: Display { makeDisplay(id: "B", visibleFrame: NSRect(x: 1000, y: 0, width: 2000, height: 1400)) }

    func testNextDisplayMapsProportionally() {
        let a = displayA, b = displayB
        let ctx = context(window: NSRect(x: 100, y: 100, width: 400, height: 300), display: a, displays: [a, b])
        let result = Preset.nextDisplay.resolve(ctx)!
        XCTAssertEqual(result.frame, NSRect(x: 1200, y: 200, width: 800, height: 600))
        XCTAssertEqual(result.cycleIndex, 0)
    }

    func testNextDisplayWrapsFromLastToFirst() {
        let a = displayA, b = displayB
        let ctx = context(window: NSRect(x: 1200, y: 200, width: 800, height: 600), display: b, displays: [a, b])
        let result = Preset.nextDisplay.resolve(ctx)!
        XCTAssertEqual(result.frame, NSRect(x: 100, y: 100, width: 400, height: 300))
    }

    func testPreviousDisplayWrapsFromFirstToLast() {
        let a = displayA, b = displayB
        let ctx = context(window: NSRect(x: 100, y: 100, width: 400, height: 300), display: a, displays: [a, b])
        let result = Preset.previousDisplay.resolve(ctx)!
        XCTAssertEqual(result.frame, NSRect(x: 1200, y: 200, width: 800, height: 600))
    }

    func testDisplaySwitchClampsSizeToDestination() {
        // A window larger than the source display does not exceed the target visibleFrame.
        let a = displayA, b = displayB
        let ctx = context(window: NSRect(x: 0, y: 0, width: 1500, height: 700), display: a, displays: [a, b])
        let result = Preset.nextDisplay.resolve(ctx)!
        XCTAssertEqual(result.frame.width, 2000)
        XCTAssertTrue(b.visibleFrame.contains(result.frame))
    }

    func testDisplaySwitchReturnsNilOnSingleDisplay() {
        XCTAssertNil(Preset.nextDisplay.resolve(context()))
        XCTAssertNil(Preset.previousDisplay.resolve(context()))
    }

    // MARK: - GridAction identity

    func testGridActionIDRoundTrip() {
        let action = GridAction(id: "grid:6x4:r0-1:c3-5")
        XCTAssertNotNil(action)
        XCTAssertEqual(action?.base, GridSize(rows: 4, cols: 6))
        XCTAssertEqual(action?.selection, GridSelection(rows: 0...1, cols: 3...5))
        XCTAssertEqual(action?.id, "grid:6x4:r0-1:c3-5")

        let built = GridAction(base: GridSize(rows: 4, cols: 6), selection: GridSelection(rows: 0...1, cols: 3...5))
        XCTAssertEqual(built.id, "grid:6x4:r0-1:c3-5")
        XCTAssertEqual(GridAction(id: built.id), built)
    }

    func testGridActionRejectsMalformedIDs() {
        XCTAssertNil(GridAction(id: "grid:6x4"))
        XCTAssertNil(GridAction(id: "grid:ax4:r0-1:c3-5"))
        XCTAssertNil(GridAction(id: "foo"))
        XCTAssertNil(GridAction(id: "grid:6x4:c0-1:r3-5"))   // prefixes swapped
        XCTAssertNil(GridAction(id: "grid:6x4:r1-0:c3-5"))   // reversed range
        XCTAssertNil(GridAction(id: "grid:6x4:r0-1:c3-5:x")) // extra component
        XCTAssertNil(GridAction(id: "grid:6x4:r0:c3-5"))
        XCTAssertNil(GridAction(id: ""))
    }

    func testGridActionResolveMatchesGridModel() {
        let action = GridAction(id: "grid:6x4:r0-1:c3-5")!
        let result = action.resolve(context())!
        let expected = GridModel(base: GridSize(rows: 4, cols: 6), density: .normal)
            .frame(for: GridSelection(rows: 0...1, cols: 3...5), in: vf)
        XCTAssertEqual(result.frame, expected)
        XCTAssertEqual(result.cycleIndex, 0)
        XCTAssertEqual(result.actionID, action.id)
        // Top two rows, right half: y at top, x = 500.
        XCTAssertEqual(result.frame, NSRect(x: 500, y: 350, width: 500, height: 350))
    }

    // MARK: - ActionCatalog

    func testCatalogResolvesPresetGridAndUnknown() {
        XCTAssertTrue(ActionCatalog.action(for: "leftHalf") is Preset)
        XCTAssertEqual((ActionCatalog.action(for: "leftHalf") as? Preset), .leftHalf)
        XCTAssertTrue(ActionCatalog.action(for: "grid:6x4:r0-0:c0-0") is GridAction)
        XCTAssertNil(ActionCatalog.action(for: "nope"))
    }

    // MARK: - Non-cycling preset

    func testNonCyclingPresetStaysAtIndexZero() {
        let first = Preset.maximize.resolve(context())!
        XCTAssertEqual(first.cycleIndex, 0)
        let second = Preset.maximize.resolve(context(window: first.frame, last: first))!
        XCTAssertEqual(second.cycleIndex, 0)
        XCTAssertEqual(second.frame, first.frame)
    }

    func testEveryPresetReportsItsRawValueAsID() {
        for preset in Preset.allCases {
            XCTAssertEqual(preset.id, preset.rawValue)
            XCTAssertEqual(Preset(rawValue: preset.id), preset)
        }
    }
}
