import SwiftUI

// Small, faithful copy of the real HUD for the General page. Sizes and colors come from the HUD's
// own tokens (Overlay/Theme.swift) so the two never drift apart.

private typealias T = SettingsTheme

struct HUDPreview: View {
    let cols: Int
    let rows: Int
    let selection: GridSelection?
    let title: String
    let displayName: String
    /// Screen visibleFrame width / height; the grid is drawn at this ratio.
    let aspect: CGFloat

    /// The live HUD shows the real app icon, which has no token.
    private static let iconRadius: CGFloat = 5

    init(cols: Int, rows: Int, selection: GridSelection?, title: String, displayName: String, aspect: CGFloat) {
        // Guard against division by zero from a bad settings file.
        self.cols = max(cols, 1)
        self.rows = max(rows, 1)
        self.selection = selection
        self.title = title
        self.displayName = displayName
        self.aspect = aspect > 0 ? aspect : 16.0 / 10.0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            grid
                .aspectRatio(aspect, contentMode: .fit)
                .padding(.top, Theme.Grid.topGap)
            hints
                .frame(maxWidth: .infinity)
                .frame(height: Theme.Footer.height)
                .padding(.top, Theme.Footer.topGap)
        }
        .padding(Theme.Panel.padding)
        // Flat offscreen fill instead of glass: no vibrancy here.
        .background(
            RoundedRectangle(cornerRadius: Theme.Panel.cornerRadius, style: .continuous)
                .fill(Color(nsColor: Theme.offscreenPanelFill))
        )
        // `strokeBorder` insets by half the line width, keeping the corner concentric.
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Panel.cornerRadius, style: .continuous)
                .strokeBorder(Color(nsColor: Theme.Panel.innerBorderColor), lineWidth: Theme.Panel.innerBorderWidth)
        )
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Grid preview, \(cols) by \(rows)")
    }

    private var header: some View {
        HStack(spacing: Theme.Header.iconTextGap) {
            RoundedRectangle(cornerRadius: Self.iconRadius, style: .continuous)
                .fill(LinearGradient(colors: [T.Colors.accent.opacity(0.95), T.Colors.accent.opacity(0.6)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: Theme.Header.iconSize, height: Theme.Header.iconSize)
            VStack(alignment: .leading, spacing: Theme.Header.rowGap) {
                Text(title)
                    .font(T.Fonts.hudTitle)
                    .foregroundStyle(T.Colors.hudText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(displayName)
                    .font(T.Fonts.hudSubtitle)
                    .foregroundStyle(T.Colors.hudSecondary)
                    .lineLimit(1)
            }
        }
    }

    /// Same keycap + label items as the real HUD's footer, from the same tokens.
    private var hints: some View {
        HStack(spacing: Theme.Footer.itemGap) {
            ForEach(Theme.Footer.hints, id: \.key) { hint in
                HStack(spacing: Theme.Footer.keyLabelGap) {
                    Text(hint.key)
                        .font(Font(Theme.Footer.keycapFont as CTFont))
                        .foregroundStyle(Color(nsColor: Theme.Footer.keycapTextColor))
                        .padding(.horizontal, Theme.Footer.keycapPaddingX)
                        .frame(minWidth: Theme.Footer.keycapMinWidth)
                        .frame(height: Theme.Footer.keycapHeight)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Footer.keycapRadius, style: .continuous)
                                .fill(Color(nsColor: Theme.Footer.keycapFill))
                        )
                    Text(hint.label)
                        .font(Font(Theme.Footer.labelFont as CTFont))
                        .foregroundStyle(Color(nsColor: Theme.Footer.labelColor))
                }
            }
        }
        .fixedSize()
    }

    /// Canvas draws in one pass: one layer instead of 576 views on a 24×24 grid.
    private var grid: some View {
        Canvas { context, size in
            let cellW = size.width / CGFloat(cols)
            let cellH = size.height / CGFloat(rows)
            let half = Theme.Grid.cellGap / 2
            let cellFill = Color(nsColor: Theme.Grid.cellFill)
            let selectedCellFill = Color(nsColor: Theme.Grid.selectedCellFill)
            func frame(row: Int, col: Int) -> CGRect {
                CGRect(x: CGFloat(col) * cellW, y: CGFloat(row) * cellH, width: cellW, height: cellH)
            }

            let selected = clampedSelection
            // Same three layers as GridView: faint selection block, cells, accent outline.
            var blockRect: CGRect?
            if let selected {
                let block = frame(row: selected.rows.lowerBound, col: selected.cols.lowerBound)
                    .union(frame(row: selected.rows.upperBound, col: selected.cols.upperBound))
                blockRect = block
                let path = Path(roundedRect: block, cornerRadius: Theme.Grid.selectionRadius, style: .continuous)
                context.fill(path, with: .color(Color(nsColor: Theme.Grid.selectionFill)))
            }

            for row in 0..<rows {
                for col in 0..<cols {
                    let rect = frame(row: row, col: col).insetBy(dx: half, dy: half)
                    let path = Path(roundedRect: rect, cornerRadius: Theme.Grid.cellRadius, style: .continuous)
                    let isSelected = selected?.contains(GridCell(row: row, col: col)) ?? false
                    context.fill(path, with: .color(isSelected ? selectedCellFill : cellFill))
                }
            }

            if let blockRect {
                let width = Theme.Grid.selectionStrokeWidth
                let inner = blockRect.insetBy(dx: width / 2, dy: width / 2)
                let radius = Theme.radius(outer: Theme.Grid.selectionRadius, inset: width / 2)
                let path = Path(roundedRect: inner, cornerRadius: radius, style: .continuous)
                context.stroke(path, with: .color(Color(nsColor: Theme.Grid.selectionStroke)), lineWidth: width)
            }
        }
    }

    /// Clamps the selection to the grid; nil if fully outside.
    private var clampedSelection: GridSelection? {
        guard let selection else { return nil }
        let r0 = max(selection.rows.lowerBound, 0), r1 = min(selection.rows.upperBound, rows - 1)
        let c0 = max(selection.cols.lowerBound, 0), c1 = min(selection.cols.upperBound, cols - 1)
        guard r0 <= r1, c0 <= c1 else { return nil }
        return GridSelection(rows: r0...r1, cols: c0...c1)
    }
}
