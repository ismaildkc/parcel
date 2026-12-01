import AppKit
import QuartzCore

// Translucent on-screen rectangle showing where the target window will go. Click-through,
// never activates, and sits one level below the HUD panels.
//
// The window is fixed at full-screen size and the rectangle is a CAShapeLayer: resizing a
// layer-backed window reallocates its backing store (≈59 MB for a full 5K @2x selection, 10-20
// times a second while dragging), whereas moving a shape layer only re-rasterizes a vector path.
// A single window is retargeted when the rectangle moves to another screen (rare), instead of
// one window per screen.
final class PreviewWindow: NSWindow {
    /// `.preview` while dragging, `.hover` very faint before a selection, `.warning` for a frame mismatch.
    enum Style { case preview, hover, warning }

    var style: Style = .preview {
        didSet {
            guard style != oldValue else { return }
            previewView.applyStyle()
        }
    }

    private let previewView = PreviewView(frame: .zero)

    /// Sized on the first `show(frame:)` to the full frame of the screen holding the rectangle.
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false

        // Click-through so the drag on the panel above is never interrupted.
        ignoresMouseEvents = true

        // One level below the `.screenSaver` HUD panels, above normal app windows.
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)

        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        isReleasedWhenClosed = false

        // No show/hide animation while dragging.
        animationBehavior = .none

        contentView = previewView
        previewView.applyStyle()
    }

    /// Never takes key focus, which would steal it from the HUD panel.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// `rect` is in AppKit screen coordinates. Only resizes the window when the screen changes.
    func show(frame rect: NSRect) {
        // Screen containing the rectangle's center, else the main screen.
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let screenFrame = (NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.screens.first)?.frame
            ?? rect

        if frame != screenFrame {
            setFrame(screenFrame, display: false)
        }

        previewView.setShapeRect(convertFromScreen(rect))

        // `orderFrontRegardless` raises without activating Parcel; skipped when already visible
        // to avoid a window server round trip on every move.
        if !isVisible {
            orderFrontRegardless()
        }
    }

    func hide() {
        orderOut(nil)
    }
}

/// Hosts the rectangle as a single `CAShapeLayer`; the view itself draws nothing on screen
/// (`updateLayer` path, so no full-screen bitmap). The stroke stays inside the rectangle.
///
/// Offscreen render (`--render-hud`, `cacheDisplay`) does not capture sublayers, so in that
/// mode the same path is drawn in `draw(_:)`; without a shape rect it fills the bounds.
private final class PreviewView: NSView {
    private let shapeLayer = CAShapeLayer()

    /// In view coordinates; nil means the whole bounds.
    private var shapeRect: NSRect?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(shapeLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// On screen, true avoids a view-sized backing bitmap; offscreen, `cacheDisplay` needs `draw(_:)`.
    override var wantsUpdateLayer: Bool { !Theme.offscreenRendering }

    override func updateLayer() {}

    /// Sublayers do not track the backing scale automatically; at 1× the stroke would blur on Retina.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        shapeLayer.contentsScale = window?.backingScaleFactor ?? 1
    }

    /// The initial attach does not trigger `viewDidChangeBackingProperties`.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        shapeLayer.contentsScale = window?.backingScaleFactor ?? 1
    }

    private var style: PreviewWindow.Style {
        (window as? PreviewWindow)?.style ?? .preview
    }

    private var tokens: (fill: NSColor, stroke: NSColor, lineWidth: CGFloat) {
        switch style {
        case .preview: return (Theme.Preview.fill, Theme.Preview.stroke, Theme.Preview.strokeWidth)
        case .hover: return (Theme.Preview.hoverFill, Theme.Preview.hoverStroke, Theme.Preview.hoverStrokeWidth)
        case .warning: return (Theme.Preview.warningFill, Theme.Preview.warningStroke, Theme.Preview.warningStrokeWidth)
        }
    }

    /// Continuous-corner path in a zero-origin `size`, inset by lineWidth/2. Shared by the
    /// shape layer and offscreen drawing.
    private func roundedPath(size: NSSize, lineWidth: CGFloat) -> CGPath {
        let inset = lineWidth / 2
        let rect = CGRect(x: inset, y: inset,
                          width: max(0, size.width - lineWidth), height: max(0, size.height - lineWidth))
        // Concentric radius; ContinuousCorner clamps it for very small rects.
        let radius = Theme.radius(outer: Theme.Preview.cornerRadius, inset: inset)
        return ContinuousCorner.path(in: rect, radius: radius)
    }

    func applyStyle() {
        let t = tokens
        withoutAnimation {
            shapeLayer.fillColor = t.fill.cgColor
            shapeLayer.strokeColor = t.stroke.cgColor
            shapeLayer.lineWidth = t.lineWidth
            shapeLayer.path = roundedPath(size: shapeLayer.bounds.size, lineWidth: t.lineWidth)
        }
        if Theme.offscreenRendering { needsDisplay = true }
    }

    /// Moves the rectangle: only the layer frame and path change, not the window buffer.
    func setShapeRect(_ rect: NSRect) {
        shapeRect = rect
        let lineWidth = tokens.lineWidth
        withoutAnimation {
            shapeLayer.frame = rect
            shapeLayer.path = roundedPath(size: rect.size, lineWidth: lineWidth)
        }
        if Theme.offscreenRendering { needsDisplay = true }
    }

    /// Disables the implicit 0.25 s CALayer animation so the preview does not lag the cursor.
    private func withoutAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    /// Offscreen render only (see `wantsUpdateLayer`).
    override func draw(_ dirtyRect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        let t = tokens
        let rect = shapeRect ?? bounds
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.translateBy(x: rect.minX, y: rect.minY)
        cg.addPath(roundedPath(size: rect.size, lineWidth: t.lineWidth))
        cg.setFillColor(t.fill.cgColor)
        cg.setStrokeColor(t.stroke.cgColor)
        cg.setLineWidth(t.lineWidth)
        cg.drawPath(using: .fillStroke)
    }
}
