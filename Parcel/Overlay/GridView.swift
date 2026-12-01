import AppKit

// Draws and tracks the mouse only; selection, density and dimming come from OverlayController
// and events go back through callbacks. Row 0 is drawn at the top (GridModel contract).
// Keyboard (Esc, ⌘/⌥ flagsChanged) is handled by the controller, not here: it affects all panels.
final class GridView: NSView {
    // Partial redraw: hover/selection changes invalidate only the old and new rects, and draw
    // skips cells outside `dirtyRect` (2 cells instead of 576 on a 24×24 grid).

    var model: GridModel = GridModel() {
        didSet { needsDisplay = true }
    }

    var selection: GridSelection? {
        didSet {
            guard selection != oldValue else { return }
            setNeedsDisplay(selectionDirtyRect(oldValue).union(selectionDirtyRect(selection)))
        }
    }

    /// Draws everything at Theme.Grid.dimmedAlpha while a drag is active on another screen.
    var isDimmed: Bool = false {
        didSet {
            guard isDimmed != oldValue else { return }
            needsDisplay = true
        }
    }

    // MARK: Callbacks

    /// Called on every cell change during a drag, including mouseDown.
    var onSelectionChanged: ((GridSelection) -> Void)?
    /// Called on mouseUp; a single click selects one cell.
    var onCommit: ((GridSelection) -> Void)?
    /// Cursor moved to another cell or left the panel (nil). Not called while dragging.
    var onHoverChanged: ((GridCell?) -> Void)?
    /// Double click selects the whole grid; called separately from `onCommit`.
    var onDoubleClick: (() -> Void)?

    override var isFlipped: Bool { false }

    // MARK: State

    private var anchorCell: GridCell?

    /// nil while dragging or when the cursor is outside.
    private var hoverCell: GridCell? {
        didSet {
            guard hoverCell != oldValue else { return }
            setNeedsDisplay(cellDirtyRect(oldValue).union(cellDirtyRect(hoverCell)))
            onHoverChanged?(hoverCell)
        }
    }

    private var trackingArea: NSTrackingArea?

    /// Called when density (⌘/⌥) or target (Tab/1-9) changes mid-drag; otherwise the next
    /// `mouseDragged` would reuse the old anchor on the new grid and `mouseUp` would apply it.
    func cancelDrag() {
        anchorCell = nil
        selection = nil
    }

    // MARK: Dirty regions

    private func cellDirtyRect(_ cell: GridCell?) -> NSRect {
        guard let cell else { return .zero }
        return model.frame(for: GridSelection(cell: cell), in: bounds)
    }

    /// Grown by corner radius + stroke so antialiased edge pixels are cleared too.
    private func selectionDirtyRect(_ selection: GridSelection?) -> NSRect {
        guard let selection else { return .zero }
        let grow = Theme.Grid.selectionRadius + Theme.Grid.selectionStrokeWidth
        return model.frame(for: selection, in: bounds).insetBy(dx: -grow, dy: -grow)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if isDimmed {
            cg.setAlpha(Theme.Grid.dimmedAlpha)
        }

        let grid = model.effective
        let area = bounds
        let radius = Theme.Grid.cellRadius
        // Read once before the loop: accent-derived colors allocate a new NSColor on each access.
        let cellFill = Theme.Grid.cellFill.cgColor
        let cellHover = Theme.Grid.cellHover.cgColor
        let selectedCellFill = Theme.Grid.selectedCellFill.cgColor

        // 1) Selection base: one faint block over the selected cells, filling the gaps so the
        //    selection reads as one area.
        let selectionRect = selection.map { model.frame(for: $0, in: area) }
        let blockRadius = Theme.Grid.selectionRadius
        if let selectionRect {
            cg.setFillColor(Theme.Grid.selectionFill.cgColor)
            cg.addPath(ContinuousCorner.path(in: selectionRect, radius: blockRadius))
            cg.fillPath()
        }

        // 2) Cells. Selected cells are denser than the block, so the gaps stay visible as lines.
        for row in 0..<grid.rows {
            for col in 0..<grid.cols {
                let cell = GridCell(row: row, col: col)
                let rect = insetRect(model.frame(for: GridSelection(cell: cell), in: area))
                guard !rect.isEmpty, rect.intersects(dirtyRect) else { continue }
                let fill: CGColor
                if selection?.contains(cell) == true {
                    fill = selectedCellFill
                } else {
                    fill = cell == hoverCell ? cellHover : cellFill
                }
                cg.setFillColor(fill)
                cg.addPath(ContinuousCorner.path(in: rect, radius: radius))
                cg.fillPath()
            }
        }

        // 3) Selection outline, so state is not conveyed by color alone. Inset by half the
        //    stroke so it does not spill outside.
        if let selectionRect {
            let strokeWidth = Theme.Grid.selectionStrokeWidth
            let strokeRect = selectionRect.insetBy(dx: strokeWidth / 2, dy: strokeWidth / 2)
            let sr = Theme.radius(outer: blockRadius, inset: strokeWidth / 2)
            cg.addPath(ContinuousCorner.path(in: strokeRect, radius: sr))
            cg.setLineWidth(strokeWidth)
            cg.setStrokeColor(Theme.Grid.selectionStroke.cgColor)
            cg.strokePath()
        }
    }

    /// Insets by gap/2; on very dense grids a cell can be smaller than the gap, so size clamps to 0.
    private func insetRect(_ r: NSRect) -> NSRect {
        let inset = Theme.Grid.cellGap / 2
        let w = max(0, r.width - 2 * inset)
        let h = max(0, r.height - 2 * inset)
        return NSRect(x: r.minX + inset, y: r.minY + inset, width: w, height: h)
    }

    // MARK: Hover (NSTrackingArea)

    // `.activeAlways`: hover must work although the nonactivating panel is never key.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard anchorCell == nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        hoverCell = model.cell(at: point, in: bounds)
    }

    override func mouseExited(with event: NSEvent) {
        hoverCell = nil
    }

    // MARK: Mouse

    /// Start a selection on the first click without a focusing click first.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        hoverCell = nil
        let point = convert(event.locationInWindow, from: nil)
        guard let cell = model.cell(at: point, in: bounds) else {
            anchorCell = nil
            return
        }
        anchorCell = cell
        let newSelection = GridSelection(cell: cell)
        selection = newSelection
        onSelectionChanged?(newSelection)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor = anchorCell else { return }
        // Clamp to bounds so dragging outside the view snaps to the nearest edge cell.
        let point = clampToBounds(convert(event.locationInWindow, from: nil))
        guard let cell = model.cell(at: point, in: bounds) else { return }

        let newSelection = GridSelection(from: anchor, to: cell)
        if newSelection != selection {
            selection = newSelection
            onSelectionChanged?(newSelection)
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { anchorCell = nil }
        // After `cancelDrag()` selection is nil, so only the double-click branch can act.
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        if let current = selection {
            onCommit?(current)
        }
    }

    private func clampToBounds(_ p: NSPoint) -> NSPoint {
        NSPoint(
            x: min(max(p.x, bounds.minX), bounds.maxX),
            y: min(max(p.y, bounds.minY), bounds.maxY)
        )
    }
}
