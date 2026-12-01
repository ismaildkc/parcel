import AppKit

/// Id format: `grid:<cols>x<rows>:r<first>-<last>:c<first>-<last>` (0-based, inclusive).
/// Example: `grid:6x4:r0-1:c3-5` is the top two rows, right three columns of a 6×4 grid.
struct GridAction: WindowAction, Equatable {
    let base: GridSize
    let selection: GridSelection

    init(base: GridSize, selection: GridSelection) {
        self.base = base
        self.selection = selection
    }

    /// nil if malformed. Values are not clamped here (GridModel clamps on resolve); only
    /// `GridSize` enforces its 1…24 rule.
    init?(id: String) {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "grid" else { return nil }

        let size = parts[1].split(separator: "x", omittingEmptySubsequences: false)
        guard size.count == 2, let cols = Int(size[0]), let rows = Int(size[1]) else { return nil }

        guard let rowRange = Self.parseRange(parts[2], prefix: "r"),
              let colRange = Self.parseRange(parts[3], prefix: "c") else { return nil }

        self.base = GridSize(rows: rows, cols: cols)
        self.selection = GridSelection(rows: rowRange, cols: colRange)
    }

    var id: String {
        "grid:\(base.cols)x\(base.rows)" +
        ":r\(selection.rows.lowerBound)-\(selection.rows.upperBound)" +
        ":c\(selection.cols.lowerBound)-\(selection.cols.upperBound)"
    }

    func resolve(_ context: ActionContext) -> ActionResult? {
        let frame = GridModel(base: base, density: .normal)
            .frame(for: selection, in: context.display.visibleFrame)
        return ActionResult(actionID: id, frame: frame, cycleIndex: 0)
    }

    // MARK: - Private

    /// "r0-1" → 0...1. Rejects first > last because ClosedRange traps on reversed bounds.
    private static func parseRange(_ piece: Substring, prefix: Character) -> ClosedRange<Int>? {
        guard piece.first == prefix else { return nil }
        let bounds = piece.dropFirst().split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2, let lo = Int(bounds[0]), let hi = Int(bounds[1]), lo <= hi else { return nil }
        return lo...hi
    }
}
