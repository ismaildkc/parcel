import XCTest
@testable import Parcel

/// Row 0 is the TOP row; the container is in AppKit coordinates (y grows upward).
final class GridModelTests: XCTestCase {

    // MARK: - Size / density

    func testDefaultModelIsFourRowsSixCols() {
        let model = GridModel()
        XCTAssertEqual(model.base, GridSize(rows: 4, cols: 6))
        XCTAssertEqual(model.effective, GridSize(rows: 4, cols: 6))
    }

    func testEffectiveAddsDensity() {
        // Additive density: default 6×4 (cols×rows) → ⌘ 8×6, ⌥ 9×7, ⌘⌥ 11×9.
        XCTAssertEqual(GridModel(density: .command).effective, GridSize(rows: 6, cols: 8))
        XCTAssertEqual(GridModel(density: .option).effective, GridSize(rows: 7, cols: 9))
        XCTAssertEqual(GridModel(density: .commandOption).effective, GridSize(rows: 9, cols: 11))
    }

    func testEffectiveIsClampedTo24() {
        // Capped at 24×24: a 24 base stays 24 with ⌘⌥; 22×22 + ⌥3 = 25 → clamped to 24.
        let maxed = GridModel(base: GridSize(rows: 24, cols: 24), density: .commandOption)
        XCTAssertEqual(maxed.effective, GridSize(rows: 24, cols: 24))

        let nearMax = GridModel(base: GridSize(rows: 22, cols: 22), density: .option)
        XCTAssertEqual(nearMax.effective, GridSize(rows: 24, cols: 24))
    }

    func testGridSizeInitClampsUserValues() {
        XCTAssertEqual(GridSize(rows: 0, cols: 99), GridSize(rows: 1, cols: 24))
    }

    // MARK: - frame(for:in:)

    func testFullSelectionReturnsContainerExactly() {
        // Non-integer-divisible visibleFrame with negative x (left monitor).
        let vf = NSRect(x: -1920, y: 37, width: 1715, height: 1057)
        for density in GridDensity.allCases {
            let model = GridModel(density: density)
            XCTAssertEqual(model.frame(for: .all(in: model.effective), in: vf), vf, "density \(density)")
        }
    }

    func testHalvesTileWithoutGapOrOverlap() {
        let model = GridModel() // 4×6
        let container = NSRect(x: 0, y: 0, width: 1000, height: 700)

        let left = model.frame(for: GridSelection(rows: 0...3, cols: 0...2), in: container)
        let right = model.frame(for: GridSelection(rows: 0...3, cols: 3...5), in: container)
        XCTAssertEqual(left.maxX, right.minX)
        XCTAssertEqual(left.minX, container.minX)
        XCTAssertEqual(right.maxX, container.maxX)
        XCTAssertEqual(left.union(right), container)

        // Row 0 is on top: upper half sits at container.maxY, lower half at container.minY.
        let top = model.frame(for: GridSelection(rows: 0...1, cols: 0...5), in: container)
        let bottom = model.frame(for: GridSelection(rows: 2...3, cols: 0...5), in: container)
        XCTAssertEqual(top.minY, bottom.maxY)
        XCTAssertEqual(top.maxY, container.maxY)
        XCTAssertEqual(bottom.minY, container.minY)
        XCTAssertEqual(top.union(bottom), container)
    }

    func testTopLeftCellIsAtTopOfContainer() {
        // 4×6 grid, 600×400 container → 100×100 cells. Row 0 / col 0 is the top-left:
        // x = 100, y = 50 + 400 − 100 = 350.
        let model = GridModel()
        let container = NSRect(x: 100, y: 50, width: 600, height: 400)
        let frame = model.frame(for: GridSelection(cell: GridCell(row: 0, col: 0)), in: container)
        XCTAssertEqual(frame, NSRect(x: 100, y: 350, width: 100, height: 100))
    }

    func testAdjacentColumnsShareEdgesOnNonIntegerCells() {
        // 1715 / 6 is not an integer; adjacent columns must still share edges and sum to the container.
        let model = GridModel()
        let container = NSRect(x: -1920, y: 37, width: 1715, height: 1057)
        var union = NSRect.null
        var previousMaxX = container.minX
        for col in 0..<model.effective.cols {
            let f = model.frame(for: GridSelection(cell: GridCell(row: 0, col: col)), in: container)
            XCTAssertEqual(f.minX, previousMaxX, "col \(col)")
            XCTAssertEqual(f.minX, f.minX.rounded(), "edges must be integral")
            previousMaxX = f.maxX
            union = union.union(f)
        }
        XCTAssertEqual(previousMaxX, container.maxX)
        XCTAssertEqual(union.minX, container.minX)
        XCTAssertEqual(union.maxX, container.maxX)
    }

    func testOutOfRangeSelectionIsClamped() {
        let model = GridModel() // 6 columns
        let container = NSRect(x: 0, y: 0, width: 1000, height: 700)
        let clamped = model.frame(for: GridSelection(rows: 0...3, cols: 0...40), in: container)
        let full = model.frame(for: GridSelection(rows: 0...3, cols: 0...5), in: container)
        XCTAssertEqual(clamped, full)
        XCTAssertEqual(clamped, container)

        // A selection starting fully outside is clamped to the last cell.
        let far = model.frame(for: GridSelection(rows: 10...12, cols: 10...12), in: container)
        let last = model.frame(for: GridSelection(cell: GridCell(row: 3, col: 5)), in: container)
        XCTAssertEqual(far, last)
    }

    // MARK: - cell(at:in:)

    func testCellAtCornersAndOutside() {
        let model = GridModel() // 4×6
        let container = NSRect(x: 100, y: 50, width: 600, height: 400)

        XCTAssertEqual(model.cell(at: NSPoint(x: container.minX + 1, y: container.maxY - 1), in: container),
                       GridCell(row: 0, col: 0))
        // Bottom-right corner (exact maxX, exact minY) → last cell.
        XCTAssertEqual(model.cell(at: NSPoint(x: container.maxX, y: container.minY), in: container),
                       GridCell(row: 3, col: 5))
        // Exactly on maxX, mid height → last column, not nil.
        XCTAssertEqual(model.cell(at: NSPoint(x: container.maxX, y: container.midY), in: container)?.col, 5)
        XCTAssertEqual(model.cell(at: NSPoint(x: container.midX, y: container.maxY), in: container)?.row, 0)
        XCTAssertNil(model.cell(at: NSPoint(x: container.maxX + 1, y: container.midY), in: container))
        XCTAssertNil(model.cell(at: NSPoint(x: container.midX, y: container.minY - 1), in: container))
    }

    func testCellRoundTripThroughFrameMidpoint() {
        // Every cell of the 9×11 ⌘⌥ grid: its frame midpoint maps back to the same cell.
        let model = GridModel(density: .commandOption)
        let grid = model.effective
        XCTAssertEqual(grid, GridSize(rows: 9, cols: 11))
        let container = NSRect(x: -1920, y: 37, width: 1715, height: 1057)
        for row in 0..<grid.rows {
            for col in 0..<grid.cols {
                let cell = GridCell(row: row, col: col)
                let f = model.frame(for: GridSelection(cell: cell), in: container)
                XCTAssertEqual(model.cell(at: NSPoint(x: f.midX, y: f.midY), in: container), cell)
            }
        }
    }

    // MARK: - GridSelection

    func testSelectionNormalizesReversedCorners() {
        let sel = GridSelection(from: GridCell(row: 3, col: 5), to: GridCell(row: 1, col: 2))
        XCTAssertEqual(sel.rows, 1...3)
        XCTAssertEqual(sel.cols, 2...5)
        XCTAssertEqual(sel, GridSelection(from: GridCell(row: 1, col: 2), to: GridCell(row: 3, col: 5)))

        XCTAssertTrue(sel.contains(GridCell(row: 1, col: 2)))
        XCTAssertTrue(sel.contains(GridCell(row: 3, col: 5)))
        XCTAssertTrue(sel.contains(GridCell(row: 2, col: 3)))
        XCTAssertFalse(sel.contains(GridCell(row: 0, col: 3)))
        XCTAssertFalse(sel.contains(GridCell(row: 2, col: 6)))
    }

    func testSingleCellSelectionAndAll() {
        let single = GridSelection(cell: GridCell(row: 2, col: 4))
        XCTAssertEqual(single.rows, 2...2)
        XCTAssertEqual(single.cols, 4...4)

        let all = GridSelection.all(in: GridSize(rows: 4, cols: 6))
        XCTAssertEqual(all.rows, 0...3)
        XCTAssertEqual(all.cols, 0...5)
    }
}
