import AppKit

/// Cycle rule: if `lastResult.actionID == id` and the window is still at `lastResult.frame`
/// (±2 pt per edge), advance `cycleIndex`; otherwise start at 0.
/// Half presets cycle through [1/2, 2/3, 1/3]; all others have a single variant.
enum Preset: String, CaseIterable, WindowAction {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case maximize, almostMaximize, center
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
    case topLeft, topRight, bottomLeft, bottomRight
    case nextDisplay, previousDisplay

    var id: String { rawValue }

    /// Stored as fractions so "1 − 2/3" lands on exactly the same edge as 1/3.
    private static let halfVariants: [Fraction] = [Fraction(1, 2), Fraction(2, 3), Fraction(1, 3)]

    func resolve(_ context: ActionContext) -> ActionResult? {
        let vf = context.display.visibleFrame

        switch self {
        // MARK: Halves (cycling)
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf:
            let variants = Self.halfVariants
            let index = nextCycleIndex(context, variantCount: variants.count)
            let f = variants[index]
            let rest = f.complement
            let frame: NSRect
            switch self {
            case .leftHalf:   frame = fractionFrame(vf, x0: .zero, x1: f,    y0: .zero, y1: .one)
            case .rightHalf:  frame = fractionFrame(vf, x0: rest,  x1: .one, y0: .zero, y1: .one)
            case .topHalf:    frame = fractionFrame(vf, x0: .zero, x1: .one, y0: rest,  y1: .one) // top = high y
            default:          frame = fractionFrame(vf, x0: .zero, x1: .one, y0: .zero, y1: f)    // bottomHalf
            }
            return ActionResult(actionID: id, frame: frame, cycleIndex: index)

        // MARK: Maximize / almost maximize / center
        case .maximize:
            return single(vf)
        case .almostMaximize:
            // 5% inset on every edge.
            return single(fractionFrame(vf, x0: Fraction(1, 20), x1: Fraction(19, 20),
                                        y0: Fraction(1, 20), y1: Fraction(19, 20)))
        case .center:
            // Keeps the current size, clamped to visibleFrame.
            let w = min(context.window.width, vf.width)
            let h = min(context.window.height, vf.height)
            let x = vf.minX + ((vf.width - w) / 2).rounded()
            let y = vf.minY + ((vf.height - h) / 2).rounded()
            return single(NSRect(x: x, y: y, width: w, height: h))

        // MARK: Thirds
        case .leftThird:
            return single(fractionFrame(vf, x0: .zero,          x1: Fraction(1, 3), y0: .zero, y1: .one))
        case .centerThird:
            return single(fractionFrame(vf, x0: Fraction(1, 3), x1: Fraction(2, 3), y0: .zero, y1: .one))
        case .rightThird:
            return single(fractionFrame(vf, x0: Fraction(2, 3), x1: .one,           y0: .zero, y1: .one))
        case .leftTwoThirds:
            return single(fractionFrame(vf, x0: .zero,          x1: Fraction(2, 3), y0: .zero, y1: .one))
        case .rightTwoThirds:
            return single(fractionFrame(vf, x0: Fraction(1, 3), x1: .one,           y0: .zero, y1: .one))

        // MARK: Quarters (top = high y)
        case .topLeft:
            return single(fractionFrame(vf, x0: .zero, x1: .half, y0: .half, y1: .one))
        case .topRight:
            return single(fractionFrame(vf, x0: .half, x1: .one,  y0: .half, y1: .one))
        case .bottomLeft:
            return single(fractionFrame(vf, x0: .zero, x1: .half, y0: .zero, y1: .half))
        case .bottomRight:
            return single(fractionFrame(vf, x0: .half, x1: .one,  y0: .zero, y1: .half))

        // MARK: Across displays
        case .nextDisplay, .previousDisplay:
            return moveToAdjacentDisplay(context, forward: self == .nextDisplay)
        }
    }

    // MARK: - Private

    private func single(_ frame: NSRect) -> ActionResult {
        ActionResult(actionID: id, frame: frame, cycleIndex: 0)
    }

    private func nextCycleIndex(_ context: ActionContext, variantCount: Int) -> Int {
        guard let last = context.lastResult,
              last.actionID == id,
              isClose(context.window, last.frame, tolerance: 2) else { return 0 }
        return (last.cycleIndex + 1) % variantCount
    }

    /// Apps can nudge frames by 1–2 pt (min size, Electron lag).
    private func isClose(_ a: NSRect, _ b: NSRect, tolerance: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.maxX - b.maxX) <= tolerance &&
        abs(a.minY - b.minY) <= tolerance && abs(a.maxY - b.maxY) <= tolerance
    }

    /// Moves the window proportionally: relative position and size in the source visibleFrame
    /// are applied to the target. nil with a single display.
    private func moveToAdjacentDisplay(_ context: ActionContext, forward: Bool) -> ActionResult? {
        let displays = context.displays
        guard displays.count >= 2,
              let current = displays.firstIndex(where: { $0.id == context.display.id }) else { return nil }

        // Wraps around.
        let count = displays.count
        let target = forward ? (current + 1) % count : (current - 1 + count) % count

        let src = context.display.visibleFrame
        let dst = displays[target].visibleFrame
        guard src.width > 0, src.height > 0 else { return nil }

        let win = context.window
        let fx = (win.minX - src.minX) / src.width
        let fy = (win.minY - src.minY) / src.height
        let fw = win.width / src.width
        let fh = win.height / src.height

        let w = min((fw * dst.width).rounded(), dst.width)
        let h = min((fh * dst.height).rounded(), dst.height)
        let x = min(max(dst.minX + (fx * dst.width).rounded(), dst.minX), dst.maxX - w)
        let y = min(max(dst.minY + (fy * dst.height).rounded(), dst.minY), dst.maxY - h)

        return single(NSRect(x: x, y: y, width: w, height: h))
    }
}

// MARK: - Fractional edge helpers

/// Rational number so the same fraction always maps to the same CGFloat (1/3 vs 1 − 2/3).
fileprivate struct Fraction {
    let num: Int
    let den: Int

    init(_ num: Int, _ den: Int) {
        self.num = num
        self.den = den
    }

    static let zero = Fraction(0, 1)
    static let half = Fraction(1, 2)
    static let one = Fraction(1, 1)

    var value: CGFloat { CGFloat(num) / CGFloat(den) }
    /// 1 − self with the same denominator (2/3 → 1/3).
    var complement: Fraction { Fraction(den - num, den) }
}

/// Same rule as GridModel: each edge is rounded separately and width = right − left, so
/// adjacent presets (left 1/3, right 2/3) meet exactly with no gap or overlap.
fileprivate func fractionFrame(_ vf: NSRect, x0: Fraction, x1: Fraction, y0: Fraction, y1: Fraction) -> NSRect {
    let left   = vf.minX + (x0.value * vf.width).rounded()
    let right  = vf.minX + (x1.value * vf.width).rounded()
    let bottom = vf.minY + (y0.value * vf.height).rounded()
    let top    = vf.minY + (y1.value * vf.height).rounded()
    return NSRect(x: left, y: bottom, width: right - left, height: top - bottom)
}
