import AppKit

/// Apple-style continuous (squircle) corner: curvature ramps in gradually from the straight edge
/// instead of jumping, so there is no visible "break" as with a plain rounded corner.
///
/// Figma's squircle approximation (smoothing 0.6 ≈ iOS/macOS): each corner is Bézier + arc +
/// Bézier, symmetric about the diagonal, using p = (1 + smoothing) · r of each edge.
///
/// Geometry is built in corner-local (u, v) coordinates and mapped out with unit direction
/// vectors, so it is independent of y-up vs y-down and works for non-square rects.
enum ContinuousCorner {
    static func path(in rect: CGRect, radius: CGFloat, smoothing: CGFloat = 0.6) -> CGPath {
        let rect = rect.standardized
        let r = min(radius, min(rect.width, rect.height) / 2)
        guard r > 0.01, rect.width > 0, rect.height > 0 else {
            return CGPath(rect: rect, transform: nil)
        }

        let pMax = min(rect.width, rect.height) / 2
        let p = min((1 + smoothing) * r, pMax)
        let xi = max(0, min(smoothing, p / r - 1)) // reduce smoothing when the edge budget is short

        let arcDeg = 90 * (1 - xi)
        let arcLen = sin(arcDeg / 2 * .pi / 180) * r * sqrt(2)
        let alpha = (90 - arcDeg) / 2
        let p3p4 = r * tan(alpha / 2 * .pi / 180)
        let beta = 45 * xi
        let c = p3p4 * cos(beta * .pi / 180)
        let d = c * tan(beta * .pi / 180)
        let b = (p - arcLen - c - d) / 3
        let a = 2 * b

        // Corner-local points (first half); the second half mirrors them across the diagonal (u ↔ v).
        let p0 = CGPoint(x: p, y: 0)                         // where the straight edge ends
        let c1 = CGPoint(x: p - a, y: 0)
        let c2 = CGPoint(x: p - a - b, y: 0)
        let p1 = CGPoint(x: p - a - b - c, y: d)             // arc start
        let p2 = CGPoint(x: d, y: p - a - b - c)             // arc end (mirror of p1)
        // Arc centered at (r, r); cubic Bézier approximation with control length k · r along the tangent.
        let theta = arcDeg * .pi / 180
        let k = 4.0 / 3.0 * tan(theta / 4)
        let center = CGPoint(x: r, y: r)
        // Tangent toward p2: the radius vector rotated 90°.
        func tangent(_ q: CGPoint) -> CGPoint { CGPoint(x: q.y - center.y, y: -(q.x - center.x)) }
        let t1 = tangent(p1), t2 = tangent(p2)
        let a1 = CGPoint(x: p1.x + t1.x * k, y: p1.y + t1.y * k)
        let a2 = CGPoint(x: p2.x - t2.x * k, y: p2.y - t2.y * k)

        // Each corner: (corner point, back direction on incoming edge e1, outgoing edge direction e2).
        // The path starts on the bottom edge and runs counter-clockwise (y-up).
        let corners: [(CGPoint, CGVector, CGVector)] = [
            (CGPoint(x: rect.maxX, y: rect.minY), CGVector(dx: -1, dy: 0), CGVector(dx: 0, dy: 1)),
            (CGPoint(x: rect.maxX, y: rect.maxY), CGVector(dx: 0, dy: -1), CGVector(dx: -1, dy: 0)),
            (CGPoint(x: rect.minX, y: rect.maxY), CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: -1)),
            (CGPoint(x: rect.minX, y: rect.minY), CGVector(dx: 0, dy: 1), CGVector(dx: 1, dy: 0)),
        ]

        let path = CGMutablePath()
        for (index, corner) in corners.enumerated() {
            let (o, e1, e2) = corner
            // (u, v) → world: corner + u·e1 + v·e2
            func w(_ q: CGPoint) -> CGPoint {
                CGPoint(x: o.x + q.x * e1.dx + q.y * e2.dx, y: o.y + q.x * e1.dy + q.y * e2.dy)
            }
            func m(_ q: CGPoint) -> CGPoint { w(CGPoint(x: q.y, y: q.x)) } // mirror (u ↔ v)
            if index == 0 { path.move(to: w(p0)) } else { path.addLine(to: w(p0)) }
            path.addCurve(to: w(p1), control1: w(c1), control2: w(c2))
            path.addCurve(to: w(p2), control1: w(a1), control2: w(a2))
            path.addCurve(to: m(p0), control1: m(c2), control2: m(c1))
        }
        path.closeSubpath()
        return path
    }

    static func bezierPath(in rect: CGRect, radius: CGFloat) -> NSBezierPath {
        NSBezierPath(cgPath: path(in: rect, radius: radius))
    }
}
