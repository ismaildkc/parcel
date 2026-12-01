import XCTest
import ApplicationServices
@testable import Parcel

/// LayoutEngine tests: snapshot (windows → ratios) and plan(layout:) (ratios → frames, two-pass matching).
/// Runs in the app host because `Display` wraps an NSScreen.
final class LayoutEngineTests: XCTestCase {

    // MARK: - Helpers

    private func makeDisplay(uuid: String,
                             frame: NSRect,
                             visibleFrame: NSRect? = nil,
                             isPrimary: Bool = false) -> Display {
        Display(
            id: DisplayID(uuid: uuid),
            screen: NSScreen.screens.first!,
            name: "T",
            frame: frame,
            visibleFrame: visibleFrame ?? frame,
            isPrimary: isPrimary
        )
    }

    private func makeWindow(pid: pid_t, title: String, bundle: String, frame: NSRect) -> WindowInfo {
        let target = TargetWindow(
            axElement: AXUIElementCreateSystemWide(),
            pid: pid,
            title: title,
            icon: nil,
            bundleID: bundle
        )
        return WindowInfo(window: target, frame: frame, bundleID: bundle)
    }

    /// Single display: 1000×800, no menu bar (frame == visibleFrame).
    private lazy var primary = makeDisplay(uuid: "A", frame: NSRect(x: 0, y: 0, width: 1000, height: 800), isPrimary: true)
    /// Second display to the right: 2000×1000.
    private lazy var second = makeDisplay(uuid: "B", frame: NSRect(x: 1000, y: 0, width: 2000, height: 1000))

    // MARK: - snapshot

    func testSnapshotStoresFractionsRelativeToVisibleFrame() {
        let w = makeWindow(pid: 1, title: "A", bundle: "x", frame: NSRect(x: 250, y: 200, width: 500, height: 400))
        let now = Date(timeIntervalSince1970: 1_000)

        let layout = LayoutEngine.snapshot(windows: [w], displays: [primary], now: now)

        XCTAssertEqual(layout.savedAt, now)
        XCTAssertEqual(layout.windows.count, 1)
        let p = layout.windows[0]
        XCTAssertEqual(p.bundleID, "x")
        XCTAssertEqual(p.title, "A")
        XCTAssertEqual(p.display, "A")
        XCTAssertEqual(p.x, 0.25, accuracy: 1e-9)
        XCTAssertEqual(p.y, 0.25, accuracy: 1e-9)
        XCTAssertEqual(p.width, 0.5, accuracy: 1e-9)
        XCTAssertEqual(p.height, 0.5, accuracy: 1e-9)
    }

    func testSnapshotSkipsWindowCenteredOutsideAllDisplays() {
        let inside = makeWindow(pid: 1, title: "in", bundle: "x", frame: NSRect(x: 100, y: 100, width: 200, height: 200))
        // Center (4100, 100) is on no display.
        let outside = makeWindow(pid: 2, title: "out", bundle: "x", frame: NSRect(x: 4000, y: 0, width: 200, height: 200))

        let layout = LayoutEngine.snapshot(windows: [outside, inside], displays: [primary, second])

        XCTAssertEqual(layout.windows.map { $0.title }, ["in"])
    }

    func testSnapshotConfigurationIDsAreSorted() {
        let layout = LayoutEngine.snapshot(windows: [], displays: [second, primary])
        XCTAssertEqual(layout.configuration.ids, ["A", "B"])
    }

    // MARK: - plan(layout:) round trip

    func testPlanLayoutRoundTripsFramesOnSameDisplays() {
        let f1 = NSRect(x: 250, y: 200, width: 500, height: 400)
        let f2 = NSRect(x: 1100, y: 50, width: 700, height: 900)
        let w1 = makeWindow(pid: 1, title: "one", bundle: "x", frame: f1)
        let w2 = makeWindow(pid: 2, title: "two", bundle: "y", frame: f2)

        let layout = LayoutEngine.snapshot(windows: [w1, w2], displays: [primary, second])
        let plan = LayoutEngine.plan(layout: layout, windows: [w1, w2], displays: [primary, second])

        XCTAssertEqual(plan.count, 2)
        XCTAssertEqual(plan[0].window.pid, 1)
        XCTAssertEqual(plan[0].frame, f1)
        XCTAssertEqual(plan[1].window.pid, 2)
        XCTAssertEqual(plan[1].frame, f2)
    }

    // MARK: - Proportional scaling to a different visibleFrame

    func testPlanLayoutScalesToDifferentVisibleFrame() {
        let w = makeWindow(pid: 1, title: "A", bundle: "x", frame: NSRect(x: 250, y: 200, width: 500, height: 400))
        let layout = LayoutEngine.snapshot(windows: [w], displays: [primary]) // ratios: 0.25, 0.25, 0.5, 0.5

        let bigger = makeDisplay(uuid: "A", frame: NSRect(x: 0, y: 0, width: 2000, height: 1000), isPrimary: true)
        let plan = LayoutEngine.plan(layout: layout, windows: [w], displays: [bigger])

        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan[0].frame, NSRect(x: 500, y: 250, width: 1000, height: 500))
    }

    // MARK: - Title matching and order

    func testPlanLayoutMatchesByTitleRegardlessOfCurrentOrder() {
        let fa = NSRect(x: 0, y: 0, width: 500, height: 800)
        let fb = NSRect(x: 500, y: 0, width: 500, height: 800)
        let a = makeWindow(pid: 1, title: "A", bundle: "com.apple.Safari", frame: fa)
        let b = makeWindow(pid: 1, title: "B", bundle: "com.apple.Safari", frame: fb)
        let layout = LayoutEngine.snapshot(windows: [a, b], displays: [primary])

        // Windows have swapped places and the order is reversed.
        let aMoved = makeWindow(pid: 1, title: "A", bundle: "com.apple.Safari", frame: fb)
        let bMoved = makeWindow(pid: 1, title: "B", bundle: "com.apple.Safari", frame: fa)
        let plan = LayoutEngine.plan(layout: layout, windows: [bMoved, aMoved], displays: [primary])

        XCTAssertEqual(plan.count, 2)
        // Output follows saved order (A, B); each returns to its saved place.
        XCTAssertEqual(plan[0].window.title, "A")
        XCTAssertEqual(plan[0].frame, fa)
        XCTAssertEqual(plan[1].window.title, "B")
        XCTAssertEqual(plan[1].frame, fb)
    }

    func testPlanLayoutMatchesUntitledWindowsByOrder() {
        let fa = NSRect(x: 0, y: 0, width: 500, height: 800)
        let fb = NSRect(x: 500, y: 0, width: 500, height: 800)
        let first = makeWindow(pid: 1, title: "", bundle: "x", frame: fa)
        let secondWin = makeWindow(pid: 2, title: "", bundle: "x", frame: fb)
        let layout = LayoutEngine.snapshot(windows: [first, secondWin], displays: [primary])

        // Positions shuffled, no titles → saved order is matched to current order.
        let firstMoved = makeWindow(pid: 1, title: "", bundle: "x", frame: NSRect(x: 10, y: 10, width: 100, height: 100))
        let secondMoved = makeWindow(pid: 2, title: "", bundle: "x", frame: NSRect(x: 20, y: 20, width: 100, height: 100))
        let plan = LayoutEngine.plan(layout: layout, windows: [firstMoved, secondMoved], displays: [primary])

        XCTAssertEqual(plan.count, 2)
        XCTAssertEqual(plan[0].window.pid, 1)
        XCTAssertEqual(plan[0].frame, fa)
        XCTAssertEqual(plan[1].window.pid, 2)
        XCTAssertEqual(plan[1].frame, fb)
    }

    // MARK: - Missing display and extra windows

    func testPlanLayoutSkipsPlacementsOnMissingDisplay() {
        let onA = makeWindow(pid: 1, title: "a", bundle: "x", frame: NSRect(x: 100, y: 100, width: 200, height: 200))
        let onB = makeWindow(pid: 2, title: "b", bundle: "y", frame: NSRect(x: 1100, y: 100, width: 200, height: 200))
        let layout = LayoutEngine.snapshot(windows: [onA, onB], displays: [primary, second])

        // Display B no longer exists.
        let plan = LayoutEngine.plan(layout: layout, windows: [onA, onB], displays: [primary])

        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan[0].window.pid, 1)
    }

    func testPlanLayoutLeavesExtraCurrentWindowsUntouched() {
        let saved = makeWindow(pid: 1, title: "a", bundle: "x", frame: NSRect(x: 100, y: 100, width: 200, height: 200))
        let layout = LayoutEngine.snapshot(windows: [saved], displays: [primary])

        let extraSameBundle = makeWindow(pid: 1, title: "z", bundle: "x", frame: NSRect(x: 0, y: 0, width: 50, height: 50))
        let extraOtherBundle = makeWindow(pid: 3, title: "q", bundle: "other", frame: NSRect(x: 0, y: 0, width: 50, height: 50))
        let plan = LayoutEngine.plan(layout: layout, windows: [extraOtherBundle, saved, extraSameBundle], displays: [primary])

        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan[0].window.title, "a")
    }
}
