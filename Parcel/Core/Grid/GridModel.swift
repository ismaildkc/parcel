import Foundation

// Row 0 is the TOP row (as the user sees it), column 0 is the leftmost.
// AppKit y grows upward, so `frame(for:in:)` lays rows out from the top down.

/// Row/column count, clamped to 1…24.
struct GridSize: Equatable {
    var rows: Int
    var cols: Int

    static let allowedRange = 1...24
    static let `default` = GridSize(rows: 4, cols: 6)

    init(rows: Int, cols: Int) {
        self.rows = min(max(rows, Self.allowedRange.lowerBound), Self.allowedRange.upperBound)
        self.cols = min(max(cols, Self.allowedRange.lowerBound), Self.allowedRange.upperBound)
    }
}

/// Modifier density: cells added to both rows and columns.
/// Additive rather than multiplicative, since ×4 on an 8×6 base would be an unreadable 32×24 panel.
enum GridDensity: CaseIterable {
    case normal
    case command
    case option
    case commandOption

    var extra: Int {
        switch self {
        case .normal: return 0
        case .command: return 2
        case .option: return 3
        case .commandOption: return 5
        }
    }
}

/// A single cell; `row` 0 is the top, `col` 0 the left.
struct GridCell: Hashable {
    var row: Int
    var col: Int
}

/// Rectangular cell selection, inclusive of both corner cells.
struct GridSelection: Equatable {
    var rows: ClosedRange<Int>
    var cols: ClosedRange<Int>

    init(rows: ClosedRange<Int>, cols: ClosedRange<Int>) {
        self.rows = rows
        self.cols = cols
    }

    /// Normalized selection from two corner cells, in any order.
    init(from a: GridCell, to b: GridCell) {
        self.rows = min(a.row, b.row)...max(a.row, b.row)
        self.cols = min(a.col, b.col)...max(a.col, b.col)
    }

    init(cell: GridCell) {
        self.init(from: cell, to: cell)
    }

    /// The whole grid (double-click behaviour).
    static func all(in size: GridSize) -> GridSelection {
        GridSelection(rows: 0...(size.rows - 1), cols: 0...(size.cols - 1))
    }

    func contains(_ cell: GridCell) -> Bool {
        rows.contains(cell.row) && cols.contains(cell.col)
    }
}

/// Grid geometry: base size + density → effective grid; selection → screen rect.
struct GridModel: Equatable {
    var base: GridSize
    var density: GridDensity

    init(base: GridSize = .default, density: GridDensity = .normal) {
        self.base = base
        self.density = density
    }

    /// Grid with density applied (e.g. 6×4, ⌘ 8×6, ⌥ 9×7, ⌘⌥ 11×9). Capped at 24×24 by `GridSize.init`.
    var effective: GridSize {
        GridSize(rows: base.rows + density.extra, cols: base.cols + density.extra)
    }

    /// Rect of the selection inside `container` (a screen's visibleFrame or a GridView's bounds,
    /// both AppKit coordinates). Selections outside the effective grid are clamped.
    func frame(for selection: GridSelection, in container: NSRect) -> NSRect {
        let grid = effective
        let sel = clamp(selection, to: grid)
        let cellW = container.width / CGFloat(grid.cols)
        let cellH = container.height / CGFloat(grid.rows)

        // Round each EDGE rather than summing rounded cell widths, so neighbouring selections share
        // the same edge (no gaps or overlaps) and selecting the whole grid yields exactly `container`.
        let x0 = container.minX + (CGFloat(sel.cols.lowerBound) * cellW).rounded()
        let x1 = container.minX + (CGFloat(sel.cols.upperBound + 1) * cellW).rounded()

        // Row 0 is at the top, so measure down from maxY.
        let y1 = container.maxY - (CGFloat(sel.rows.lowerBound) * cellH).rounded()
        let y0 = container.maxY - (CGFloat(sel.rows.upperBound + 1) * cellH).rounded()

        return NSRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Cell under `point` (container coordinates), or nil if outside.
    func cell(at point: NSPoint, in container: NSRect) -> GridCell? {
        // `NSRect.contains` excludes the maxX/maxY edge, so check a closed range by hand.
        guard point.x >= container.minX, point.x <= container.maxX,
              point.y >= container.minY, point.y <= container.maxY else { return nil }

        let grid = effective
        let cellW = container.width / CGFloat(grid.cols)
        let cellH = container.height / CGFloat(grid.rows)

        let rawCol = cellW > 0 ? Int(((point.x - container.minX) / cellW).rounded(.down)) : 0
        let rawRow = cellH > 0 ? Int(((container.maxY - point.y) / cellH).rounded(.down)) : 0

        // A point exactly on maxX/minY yields the next index; clamp to the last cell.
        return GridCell(
            row: min(max(rawRow, 0), grid.rows - 1),
            col: min(max(rawCol, 0), grid.cols - 1)
        )
    }

    /// Clamps the selection to the grid (e.g. 0…40 → 0…5 on a 6-column grid).
    private func clamp(_ selection: GridSelection, to grid: GridSize) -> GridSelection {
        func clampRange(_ r: ClosedRange<Int>, max last: Int) -> ClosedRange<Int> {
            let lo = min(max(r.lowerBound, 0), last)
            let hi = min(max(r.upperBound, 0), last)
            return lo...hi
        }
        return GridSelection(
            rows: clampRange(selection.rows, max: grid.rows - 1),
            cols: clampRange(selection.cols, max: grid.cols - 1)
        )
    }
}
