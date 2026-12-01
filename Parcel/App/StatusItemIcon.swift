import AppKit

/// Menu bar icon: a rounded square split into four unequal parcels, top-right filled, matching
/// the app icon. The warning variant adds a small badge (Accessibility missing).
/// Template image: only alpha matters, so the badge cannot be red; contrast comes from shape.
enum StatusItemIcon {
    private static let size = NSSize(width: 16, height: 16)

    // MARK: Parcel geometry (pt, 16×16 canvas)

    private static let squareInset: CGFloat = 1
    /// Measured at the outer edge.
    private static let cornerRadius: CGFloat = 3.5
    /// Target width; snapped to whole pixels per scale (see `Grid`).
    private static let lineWidth: CGFloat = 1.5
    /// Fraction from the left; the unequal split is part of the identity.
    private static let verticalCut: CGFloat = 0.40
    /// Fraction from the bottom.
    private static let horizontalCut: CGFloat = 0.60

    // MARK: Badge

    /// Smallest legible size on a 16 pt icon.
    private static let badgeDiameter: CGFloat = 6

    /// Ring erased around the badge so it does not merge with the strokes.
    private static let badgeGap: CGFloat = 1.5

    static func image(warning: Bool) -> NSImage {
        // Drawing handler runs per scale, so the icon stays sharp at any resolution.
        let image = NSImage(size: size, flipped: false) { rect in
            drawParcel(in: rect)
            if warning {
                drawBadge(in: rect)
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = warning ? "Parcel — Accessibility permission required" : "Parcel"
        return image
    }

    // MARK: - Pixel snapping

    /// A 1.5 pt stroke blurs at 1x. Width is rounded down to whole pixels (1x → 1 px, 2x → 3 px)
    /// and centers go to pixel centers for odd widths, pixel edges for even widths.
    private struct Grid {
        let scale: CGFloat
        let lineWidth: CGFloat   // pt, whole pixels

        init(context: NSGraphicsContext, targetWidth: CGFloat) {
            // AppKit sets the CTM scale to the backing scale for drawing handlers.
            let s = abs(context.cgContext.ctm.a)
            scale = s > 0 ? s : 1
            let pixels = max(1, (targetWidth * scale).rounded(.down))
            lineWidth = pixels / scale
        }

        func snap(_ value: CGFloat) -> CGFloat {
            let p = value * scale
            let odd = (lineWidth * scale).truncatingRemainder(dividingBy: 2) == 1
            return (odd ? p.rounded(.down) + 0.5 : p.rounded()) / scale
        }
    }

    // MARK: - Parcel

    private static func drawParcel(in rect: NSRect) {
        guard let context = NSGraphicsContext.current else { return }
        let grid = Grid(context: context, targetWidth: lineWidth)
        let lw = grid.lineWidth

        // Stroke-center rectangle: outer edge at `squareInset`, center half a stroke inside.
        let outer = rect.insetBy(dx: squareInset, dy: squareInset)
        let center = NSRect(x: grid.snap(outer.minX + lw / 2), y: grid.snap(outer.minY + lw / 2),
                            width: 0, height: 0)
            .union(NSRect(x: grid.snap(outer.maxX - lw / 2), y: grid.snap(outer.maxY - lw / 2),
                          width: 0, height: 0))
        let cutX = grid.snap(outer.minX + outer.width * verticalCut)
        let cutY = grid.snap(outer.minY + outer.height * horizontalCut)

        // Outer shape, used as a clip.
        let outerPath = NSBezierPath(roundedRect: center.insetBy(dx: -lw / 2, dy: -lw / 2),
                                     xRadius: cornerRadius, yRadius: cornerRadius)

        NSColor.black.set()

        // Filled top-right parcel, clipped to the outer shape.
        context.saveGraphicsState()
        outerPath.addClip()
        NSRect(x: cutX, y: cutY, width: rect.maxX - cutX, height: rect.maxY - cutY).fill()
        context.restoreGraphicsState()

        let frame = NSBezierPath(roundedRect: center, xRadius: cornerRadius - lw / 2, yRadius: cornerRadius - lw / 2)
        frame.lineWidth = lw
        frame.stroke()

        let cuts = NSBezierPath()
        cuts.move(to: NSPoint(x: cutX, y: center.minY))
        cuts.line(to: NSPoint(x: cutX, y: center.maxY))
        cuts.move(to: NSPoint(x: center.minX, y: cutY))
        cuts.line(to: NSPoint(x: center.maxX, y: cutY))
        cuts.lineWidth = lw
        cuts.lineCapStyle = .butt
        cuts.stroke()
    }

    // MARK: - Badge

    private static func drawBadge(in rect: NSRect) {
        guard let context = NSGraphicsContext.current else { return }
        let badge = NSRect(x: rect.maxX - badgeDiameter, y: rect.minY,
                           width: badgeDiameter, height: badgeDiameter)

        // `.destinationOut` erases a transparent ring that cuts the strokes around the badge.
        context.saveGraphicsState()
        context.compositingOperation = .destinationOut
        NSColor.black.setFill()
        NSBezierPath(ovalIn: badge.insetBy(dx: -badgeGap, dy: -badgeGap)).fill()
        context.restoreGraphicsState()

        NSColor.black.setFill()
        NSBezierPath(ovalIn: badge).fill()
    }
}
