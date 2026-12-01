#!/usr/bin/env swift
// Generates the Parcel app icon: a macOS rounded square split into unequal parcels (like a
// cadastral map, not a grid), with one parcel filled in the accent color.
//
// Usage:
//   swift scripts/make-icon.swift                              # variant 1 → Parcel/Resources/Assets.xcassets
//   swift scripts/make-icon.swift --variant N                  # writes variant N (1|2|3) to the asset catalog
//   swift scripts/make-icon.swift --variant N --preview <dir>  # only writes <dir>/variant-N-{1024,128,32}.png
//   swift scripts/make-icon.swift [--variant N] <Assets.xcassets dir>
//
// After writing, rebuild. If Dock/Finder keep a cached icon, delete `build/` and rebuild.
//
// Variants:
//   1  dark slate ground, light lines (white 18%), accent blue parcel + subtle inner glow
//   2  warm light ground (#F3EFE6 → #E8E2D6), dark lines (black 22%), accent blue parcel
//   3  accent blue ground, white lines (white 35%), white parcel (90%)
//
// The three layers are separate functions so each can be exported on its own (e.g. Icon Composer).
// Pure CoreGraphics and deterministic: no timestamps, randomness or system colors.

import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// MARK: - Colors and proportions

struct Palette {
    static let bgTop    = rgb(0x1C1F26)
    static let bgBottom = rgb(0x2A2F3A)
    static let border   = rgb(0xFFFFFF, alpha: 0.08) // matches the HUD inner border
    static let accent   = rgb(0x2F7CF6, alpha: 0.95)

    static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [
            CGFloat((hex >> 16) & 0xFF) / 255,
            CGFloat((hex >> 8) & 0xFF) / 255,
            CGFloat(hex & 0xFF) / 255,
            alpha,
        ])!
    }
}

/// Apple's macOS icon template: 824 px square on a 1024 canvas, 100 px margin, corner ≈ 22.5%.
struct Proportions {
    static let inset: CGFloat = 100.0 / 1024.0
    static let cornerRadius: CGFloat = 0.225      // relative to the square's side
    static let borderWidth: CGFloat = 0.006
}

/// All values relative to the square's side (0..1), y down. Horizontal cuts span only some
/// columns, so it reads as a map rather than a grid.
struct ParcelPlan {
    /// Three columns: 38% / 30% / 32%.
    static let verticalCuts: [CGFloat] = [0.38, 0.68]
    /// y and the x range each cut spans.
    static let horizontalCuts: [(y: CGFloat, x0: CGFloat, x1: CGFloat)] = [
        (y: 0.60, x0: 0.00, x1: 0.38),
        (y: 0.40, x0: 0.38, x1: 1.00),
        (y: 0.74, x0: 0.68, x1: 1.00),   // 7 parcels in total
    ]
    /// Top parcel of the middle column.
    static let filled = CGRect(x: 0.38, y: 0.00, width: 0.30, height: 0.40)
    static let lineWidth: CGFloat = 0.012
    static let parcelRadius: CGFloat = 0.02
}

struct Variant {
    let bgTop: CGColor
    let bgBottom: CGColor
    let border: CGColor?
    let line: CGColor
    let parcel: CGColor
    let innerGlow: CGColor?

    static func number(_ n: Int) -> Variant? {
        switch n {
        case 1:
            return Variant(bgTop: Palette.bgTop, bgBottom: Palette.bgBottom, border: Palette.border,
                           line: Palette.rgb(0xFFFFFF, alpha: 0.18), parcel: Palette.accent,
                           innerGlow: Palette.rgb(0xFFFFFF, alpha: 0.55))
        case 2:
            return Variant(bgTop: Palette.rgb(0xF3EFE6), bgBottom: Palette.rgb(0xE8E2D6),
                           border: Palette.rgb(0x000000, alpha: 0.06),
                           line: Palette.rgb(0x000000, alpha: 0.22), parcel: Palette.accent, innerGlow: nil)
        case 3:
            return Variant(bgTop: Palette.rgb(0x3F8DFF), bgBottom: Palette.rgb(0x2367DB),
                           border: Palette.rgb(0xFFFFFF, alpha: 0.10),
                           line: Palette.rgb(0xFFFFFF, alpha: 0.35), parcel: Palette.rgb(0xFFFFFF, alpha: 0.90),
                           innerGlow: nil)
        default:
            return nil
        }
    }
}

// MARK: - Continuous (squircle) corner

/// Bézier approximation of the continuous corner (Figma's squircle formula, smoothing 0.6).
/// y down; one corner segment is rotated 90° for each corner. The canonical version is
/// Parcel/Overlay/ContinuousCorner.swift (y up, non-square rects); this copy is script-only.
func continuousRoundedRect(_ rect: CGRect, radius: CGFloat, smoothing: CGFloat = 0.6) -> CGPath {
    let r = min(radius, min(rect.width, rect.height) / 2)
    let pMax = min(rect.width, rect.height) / 2
    let p = min((1 + smoothing) * r, pMax)
    let xi = max(0, min(smoothing, p / r - 1)) // reduce smoothing when space is short

    let arcDeg = 90 * (1 - xi)
    let arcLen = sin(arcDeg / 2 * .pi / 180) * r * sqrt(2)
    let alpha = (90 - arcDeg) / 2
    let p3p4 = r * tan(alpha / 2 * .pi / 180)
    let beta = 45 * xi
    let c = p3p4 * cos(beta * .pi / 180)
    let d = c * tan(beta * .pi / 180)
    let b = (p - arcLen - c - d) / 3
    let a = 2 * b

    let w = rect.width, h = rect.height
    let path = CGMutablePath()
    let center = CGPoint(x: rect.midX, y: rect.midY)

    // Top-right corner in local (0,0)-(w,h) space, rotated by `t`.
    func corner(into path: CGMutablePath, transform t: CGAffineTransform) {
        var pt = CGPoint(x: w - p, y: 0)
        path.addLine(to: pt.applying(t))
        // Straight edge into the arc
        let c1 = CGPoint(x: pt.x + a, y: pt.y)
        let c2 = CGPoint(x: pt.x + a + b, y: pt.y)
        pt = CGPoint(x: pt.x + a + b + c, y: pt.y + d)
        path.addCurve(to: pt.applying(t), control1: c1.applying(t), control2: c2.applying(t))
        // Arc as a single cubic
        let arcCenter = CGPoint(x: w - r, y: r)
        let start = pt
        let end = CGPoint(x: pt.x + arcLen, y: pt.y + arcLen)
        let theta = arcDeg * .pi / 180
        let k = 4.0 / 3.0 * tan(theta / 4)
        let ts = CGPoint(x: -(start.y - arcCenter.y), y: start.x - arcCenter.x) // clockwise tangent (y down)
        let te = CGPoint(x: -(end.y - arcCenter.y), y: end.x - arcCenter.x)
        let ac1 = CGPoint(x: start.x + ts.x * k, y: start.y + ts.y * k)
        let ac2 = CGPoint(x: end.x - te.x * k, y: end.y - te.y * k)
        path.addCurve(to: end.applying(t), control1: ac1.applying(t), control2: ac2.applying(t))
        pt = end
        // Arc into the vertical edge
        let d1 = CGPoint(x: pt.x + d, y: pt.y + c)
        let d2 = CGPoint(x: pt.x + d, y: pt.y + b + c)
        pt = CGPoint(x: pt.x + d, y: pt.y + a + b + c)
        path.addCurve(to: pt.applying(t), control1: d1.applying(t), control2: d2.applying(t))
    }

    let base = CGAffineTransform(translationX: rect.minX, y: rect.minY)
    path.move(to: CGPoint(x: p, y: 0).applying(base))
    for quarter in 0..<4 {
        let rot = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: CGFloat(quarter) * .pi / 2)
            .translatedBy(x: -center.x, y: -center.y)
        // 90° rotation only works for squares, which the icon always is.
        corner(into: path, transform: base.concatenating(rot))
    }
    path.closeSubpath()
    _ = h
    return path
}

// MARK: - Canvas and pixel snapping

struct Canvas {
    let pixels: Int
    let square: CGRect
    let shape: CGPath
    let lineWidth: CGFloat    // whole px, at least 1

    init(pixels: Int) {
        self.pixels = pixels
        let S = CGFloat(pixels)
        let inset = (S * Proportions.inset).rounded()
        square = CGRect(x: inset, y: inset, width: S - 2 * inset, height: S - 2 * inset)
        shape = continuousRoundedRect(square, radius: square.width * Proportions.cornerRadius)
        lineWidth = max(1, (square.width * ParcelPlan.lineWidth).rounded())
    }

    func x(_ u: CGFloat) -> CGFloat { square.minX + u * square.width }
    func y(_ u: CGFloat) -> CGFloat { square.minY + u * square.height }

    /// Odd widths snap to pixel centers, even widths to pixel edges; keeps 1 px lines sharp at 32 px.
    func snap(_ v: CGFloat) -> CGFloat {
        lineWidth.truncatingRemainder(dividingBy: 2) == 1 ? v.rounded(.down) + 0.5 : v.rounded()
    }
}

// MARK: - Layers

/// Layer 1: vertical gradient and inner border, clipped to the shape.
func drawGround(_ ctx: CGContext, _ c: Canvas, _ v: Variant) {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    ctx.saveGState()
    ctx.addPath(c.shape)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: cs, colors: [v.bgTop, v.bgBottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: c.square.midX, y: c.square.minY),
                           end: CGPoint(x: c.square.midX, y: c.square.maxY), options: [])
    if let border = v.border {
        // Doubled width because the clip hides the outer half.
        let bw = max(c.square.width * Proportions.borderWidth, 1)
        ctx.addPath(c.shape)
        ctx.setStrokeColor(border)
        ctx.setLineWidth(bw * 2)
        ctx.strokePath()
    }
    ctx.restoreGState()
}

/// Layer 2: parcel lines, clipped to the shape. Ends overshoot the square so no gap shows at the corners.
func drawParcelLines(_ ctx: CGContext, _ c: Canvas, _ v: Variant) {
    ctx.saveGState()
    ctx.addPath(c.shape)
    ctx.clip()
    ctx.setStrokeColor(v.line)
    ctx.setLineWidth(c.lineWidth)
    ctx.setLineCap(.butt)
    let path = CGMutablePath()
    for u in ParcelPlan.verticalCuts {
        let x = c.snap(c.x(u))
        path.move(to: CGPoint(x: x, y: c.square.minY - 1))
        path.addLine(to: CGPoint(x: x, y: c.square.maxY + 1))
    }
    for cut in ParcelPlan.horizontalCuts {
        let y = c.snap(c.y(cut.y))
        // Extends to the vertical line's center so T-joints have no gap.
        let x0 = cut.x0 <= 0 ? c.square.minX - 1 : c.snap(c.x(cut.x0))
        let x1 = cut.x1 >= 1 ? c.square.maxX + 1 : c.snap(c.x(cut.x1))
        path.move(to: CGPoint(x: x0, y: y))
        path.addLine(to: CGPoint(x: x1, y: y))
    }
    ctx.addPath(path)
    ctx.strokePath()
    ctx.restoreGState()
}

/// Layer 3: filled parcel, half a line inside the cuts. Edges on the square's border overshoot
/// and are clipped so no rounded corner or gap shows there.
func drawFilledParcel(_ ctx: CGContext, _ c: Canvas, _ v: Variant) {
    let f = ParcelPlan.filled
    let half = c.lineWidth / 2
    let r = c.square.width * ParcelPlan.parcelRadius
    let x0 = f.minX <= 0 ? c.square.minX - r : c.snap(c.x(f.minX)) + half
    let x1 = f.maxX >= 1 ? c.square.maxX + r : c.snap(c.x(f.maxX)) - half
    let y0 = f.minY <= 0 ? c.square.minY - r : c.snap(c.y(f.minY)) + half
    let y1 = f.maxY >= 1 ? c.square.maxY + r : c.snap(c.y(f.maxY)) - half
    let rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    let parcel = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)

    ctx.saveGState()
    ctx.addPath(c.shape)
    ctx.clip()
    ctx.addPath(parcel)
    ctx.setFillColor(v.parcel)
    ctx.fillPath()

    if let glow = v.innerGlow, c.pixels >= 64 {
        // Inner glow: clip to the parcel and fill its outside with a shadow so only the shadow bleeds in.
        ctx.addPath(parcel)
        ctx.clip()
        ctx.setShadow(offset: .zero, blur: c.square.width * 0.03, color: glow)
        let outside = CGMutablePath()
        outside.addRect(rect.insetBy(dx: -c.square.width, dy: -c.square.width))
        outside.addPath(parcel)
        ctx.addPath(outside)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fillPath(using: .evenOdd)
    }
    ctx.restoreGState()
}

// MARK: - Render

func renderIcon(pixels: Int, variant: Variant) -> CGImage {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Flip to y down (top-left origin); design values use this system.
    ctx.translateBy(x: 0, y: CGFloat(pixels))
    ctx.scaleBy(x: 1, y: -1)

    let canvas = Canvas(pixels: pixels)
    drawGround(ctx, canvas, variant)
    drawParcelLines(ctx, canvas, variant)
    drawFilledParcel(ctx, canvas, variant)
    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "make-icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "could not open PNG destination: \(url.path)"])
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "make-icon", code: 2, userInfo: [NSLocalizedDescriptionKey: "could not write PNG: \(url.path)"])
    }
}

// MARK: - Asset catalog

/// Sizes Xcode expects for a macOS AppIcon: 16/32/128/256/512 pt at 1x and 2x.
let iconSlots: [(points: Int, scale: Int)] = [
    (16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2),
]

func filename(points: Int, scale: Int) -> String {
    scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@\(scale)x.png"
}

func appIconContentsJSON() -> String {
    let images = iconSlots.map { slot in
        """
            {
              "filename" : "\(filename(points: slot.points, scale: slot.scale))",
              "idiom" : "mac",
              "scale" : "\(slot.scale)x",
              "size" : "\(slot.points)x\(slot.points)"
            }
        """
    }.joined(separator: ",\n")
    return """
    {
      "images" : [
    \(images)
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }

    """
}

let rootContentsJSON = """
{
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}

"""

// MARK: - main

func fail(_ message: String) -> Never {
    FileHandle.standardError.write("error: \(message)\n".data(using: .utf8)!)
    exit(1)
}

var variantNumber = 1
var previewDir: URL?
var positional: [String] = []
var args = Array(CommandLine.arguments.dropFirst())
while !args.isEmpty {
    let arg = args.removeFirst()
    switch arg {
    case "--variant":
        guard let raw = args.first, let n = Int(raw), Variant.number(n) != nil else { fail("--variant expects 1|2|3") }
        args.removeFirst()
        variantNumber = n
    case "--preview":
        guard let dir = args.first else { fail("--preview expects <dir>") }
        args.removeFirst()
        previewDir = URL(fileURLWithPath: dir)
    default:
        positional.append(arg)
    }
}
let variant = Variant.number(variantNumber)!

do {
    if let previewDir {
        // Preview only: three sizes, asset catalog untouched.
        try FileManager.default.createDirectory(at: previewDir, withIntermediateDirectories: true)
        for px in [1024, 128, 32] {
            let url = previewDir.appendingPathComponent("variant-\(variantNumber)-\(px).png")
            try writePNG(renderIcon(pixels: px, variant: variant), to: url)
            print("wrote: \(url.path)")
        }
        exit(0)
    }

    let scriptDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    let defaultOut = scriptDir.appendingPathComponent("../Parcel/Resources/Assets.xcassets").standardizedFileURL
    let outDir = positional.first.map { URL(fileURLWithPath: $0) } ?? defaultOut
    let setDir = outDir.appendingPathComponent("AppIcon.appiconset")

    try FileManager.default.createDirectory(at: setDir, withIntermediateDirectories: true)
    try rootContentsJSON.write(to: outDir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
    try appIconContentsJSON().write(to: setDir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

    var cache: [Int: CGImage] = [:]
    for slot in iconSlots {
        let px = slot.points * slot.scale
        let image = cache[px] ?? renderIcon(pixels: px, variant: variant)
        cache[px] = image
        let url = setDir.appendingPathComponent(filename(points: slot.points, scale: slot.scale))
        try writePNG(image, to: url)
        print("wrote: \(url.lastPathComponent) (\(px)px)")
    }
    print("done: \(setDir.path) (variant \(variantNumber))")
} catch {
    fail(error.localizedDescription)
}
