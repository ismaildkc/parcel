import AppKit

// One borderless panel per screen, centered, with header (app icon, window title, screen name),
// GridView and a row of key hints. The grid area matches the screen's aspect ratio. Frames are set by
// hand because the panel never resizes:
//
//   ┌────────────────────────────────┐  ─┐ padding
//   │ [icon] Window title            │   │ header (max of icon and two text lines)
//   │        Screen name             │   │
//   │                                │  ─┤ Grid.topGap
//   │ ┌────────────────────────────┐ │   │
//   │ │         GridView           │ │   │ gridHeight = width × (screen h / screen w)
//   │ └────────────────────────────┘ │   │
//   │                                │  ─┤ Footer.topGap
//   │    [⌘] +2  [⌥] +3  [esc] close │   │ Footer.height
//   └────────────────────────────────┘  ─┘ padding
final class OverlayPanel: NSPanel {
    let display: Display
    let gridView: GridView

    private let iconView: NSImageView
    private let titleLabel: NSTextField
    private let subtitleLabel: NSTextField
    private let hintsView: FooterHintsView

    /// Creates a hidden panel for the screen; ordering front is the controller's job.
    init(display: Display, model: GridModel) {
        self.display = display

        let vf = display.visibleFrame
        let padding = Theme.Panel.padding
        let width = min(max(vf.width * Theme.Panel.widthRatio, Theme.Panel.minWidth), Theme.Panel.maxWidth)
        let innerWidth = width - 2 * padding
        let gridHeight = vf.width > 0 ? (innerWidth * vf.height / vf.width).rounded() : innerWidth

        // Window titles truncate in the middle: the app name usually sits at the end.
        let title = Self.makeLabel(font: Theme.Header.titleFont, color: .labelColor, lineBreakMode: .byTruncatingMiddle)
        let subtitle = Self.makeLabel(font: Theme.Header.subtitleFont, color: .secondaryLabelColor)
        let hint = FooterHintsView(frame: .zero)

        let titleHeight = title.intrinsicContentSize.height
        let subtitleHeight = subtitle.intrinsicContentSize.height
        let textBlockHeight = titleHeight + Theme.Header.rowGap + subtitleHeight
        let headerHeight = max(Theme.Header.iconSize, textBlockHeight)

        let panelHeight = padding
            + Theme.Footer.height + Theme.Footer.topGap
            + gridHeight + Theme.Grid.topGap
            + headerHeight
            + padding

        let origin = NSPoint(
            x: (vf.midX - width / 2).rounded(),
            y: (vf.midY - panelHeight / 2).rounded()
        )
        let contentRect = NSRect(origin: origin, size: NSSize(width: width, height: panelHeight))

        // Subviews bottom-up; all `let`s must be assigned before super.init.
        hint.frame = NSRect(x: padding, y: padding, width: innerWidth, height: Theme.Footer.height)
        self.hintsView = hint

        let gridFrame = NSRect(
            x: padding,
            y: hint.frame.maxY + Theme.Footer.topGap,
            width: innerWidth,
            height: gridHeight
        )
        let grid = GridView(frame: gridFrame)
        grid.model = model
        self.gridView = grid

        let headerY = gridFrame.maxY + Theme.Grid.topGap

        let icon = NSImageView(frame: NSRect(
            x: padding,
            y: headerY + ((headerHeight - Theme.Header.iconSize) / 2).rounded(),
            width: Theme.Header.iconSize,
            height: Theme.Header.iconSize
        ))
        icon.imageScaling = .scaleProportionallyUpOrDown
        self.iconView = icon

        let textX = icon.frame.maxX + Theme.Header.iconTextGap
        let textWidth = width - textX - padding
        let textBlockY = headerY + ((headerHeight - textBlockHeight) / 2).rounded()
        subtitle.frame = NSRect(x: textX, y: textBlockY, width: textWidth, height: subtitleHeight)
        title.frame = NSRect(
            x: textX,
            y: subtitle.frame.maxY + Theme.Header.rowGap,
            width: textWidth,
            height: titleHeight
        )
        subtitle.stringValue = display.name
        self.titleLabel = title
        self.subtitleLabel = subtitle

        // `.nonactivatingPanel`: clicking the panel does not activate Parcel, so the target
        // window keeps focus.
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = false
        // Show on the current Space, above full-screen apps, and stay out of Mission Control.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        // Hidden with orderOut, not close(); the controller owns the reference.
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        alphaValue = 0

        let root = Self.makeBackground(size: contentRect.size)
        // Stays dark in light mode, like system HUDs, so label colors resolve for a dark background.
        root.appearance = NSAppearance(named: .darkAqua)
        contentView = root

        root.addSubview(iconView)
        root.addSubview(titleLabel)
        root.addSubview(subtitleLabel)
        root.addSubview(gridView)
        root.addSubview(hintsView)
        // Border on top; passes mouse events through.
        root.addSubview(PanelBorderView(frame: root.bounds))

        setTarget(icon: nil, title: "")
    }

    func setTarget(icon: NSImage?, title: String) {
        iconView.image = icon
        titleLabel.stringValue = title.isEmpty ? "Untitled" : title
    }

    /// Fade in with a small rise (Theme.Motion); instant with Reduce Motion.
    ///
    /// `orderFrontRegardless` because Parcel is a background app and `orderFront` may not raise
    /// the panel. Not `makeKeyAndOrderFront`: the controller decides which panel becomes key.
    func fadeIn() {
        let finalFrame = frame
        let duration = Theme.Motion.fadeIn
        guard duration > 0 else {
            alphaValue = 1
            orderFrontRegardless()
            return
        }
        var startFrame = finalFrame
        startFrame.origin.y -= Theme.Motion.rise
        setFrame(startFrame, display: false)
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().alphaValue = 1
            self.animator().setFrame(finalFrame, display: true)
        }
    }

    func fadeOut(completion: (() -> Void)? = nil) {
        let duration = Theme.Motion.fadeOut
        guard duration > 0 else {
            alphaValue = 0
            orderOut(nil)
            completion?()
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            self.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.orderOut(nil)
            completion?()
        })
    }

    // Must be key to receive Esc and flagsChanged; nonactivating, so the app stays in the background.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // MARK: Helpers

    private static func makeLabel(
        font: NSFont,
        color: NSColor,
        lineBreakMode: NSLineBreakMode = .byTruncatingTail
    ) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = font
        label.textColor = color
        label.lineBreakMode = lineBreakMode
        label.usesSingleLineMode = true
        label.maximumNumberOfLines = 1
        label.cell?.truncatesLastVisibleLine = true
        return label
    }

    /// Vibrancy when live, a flat fill when rendering offscreen.
    private static func makeBackground(size: NSSize) -> NSView {
        let bounds = NSRect(origin: .zero, size: size)
        if Theme.offscreenRendering {
            return OffscreenBackgroundView(frame: bounds)
        }
        let effect = NSVisualEffectView(frame: bounds)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = Theme.Panel.cornerRadius
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        return effect
    }
}

/// Background for `--render-hud`: vibrancy does not draw without the window server.
private final class OffscreenBackgroundView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        Theme.offscreenPanelFill.setFill()
        ContinuousCorner.bezierPath(in: bounds, radius: Theme.Panel.cornerRadius).fill()
    }
}

/// Footer hints: "[⌘] +2  [⌥] +3  [esc] close", centered as a group.
///
/// Drawn in `draw(_:)` rather than with CALayers so the keycaps also show up in the offscreen
/// render (`cacheDisplay` does not capture sublayers).
private final class FooterHintsView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let f = Theme.Footer.self
        let keyAttrs: [NSAttributedString.Key: Any] = [.font: f.keycapFont, .foregroundColor: f.keycapTextColor]
        let labelAttrs: [NSAttributedString.Key: Any] = [.font: f.labelFont, .foregroundColor: f.labelColor]

        // Measure first: the group can only be centered once its total width is known.
        let items = f.hints.map { hint -> (key: NSAttributedString, label: NSAttributedString, capWidth: CGFloat) in
            let key = NSAttributedString(string: hint.key, attributes: keyAttrs)
            let label = NSAttributedString(string: hint.label, attributes: labelAttrs)
            let capWidth = max(f.keycapMinWidth, ceil(key.size().width) + 2 * f.keycapPaddingX)
            return (key, label, capWidth)
        }
        let total = items.reduce(CGFloat(0)) { $0 + $1.capWidth + f.keyLabelGap + ceil($1.label.size().width) }
            + f.itemGap * CGFloat(max(items.count - 1, 0))

        var x = (bounds.midX - total / 2).rounded()
        for item in items {
            let cap = NSRect(
                x: x,
                y: ((bounds.height - f.keycapHeight) / 2).rounded(),
                width: item.capWidth,
                height: f.keycapHeight
            )
            f.keycapFill.setFill()
            ContinuousCorner.bezierPath(in: cap, radius: f.keycapRadius).fill()

            let keySize = item.key.size()
            item.key.draw(at: NSPoint(
                x: (cap.midX - keySize.width / 2).rounded(),
                y: (cap.midY - keySize.height / 2).rounded()
            ))

            let labelSize = item.label.size()
            x = cap.maxX + f.keyLabelGap
            item.label.draw(at: NSPoint(x: x, y: (bounds.midY - labelSize.height / 2).rounded()))
            x += ceil(labelSize.width) + f.itemGap
        }
    }
}

/// 1pt inner border as a separate top view so it looks the same on both backgrounds;
/// `hitTest` returns nil so the GridView below gets the mouse.
private final class PanelBorderView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let w = Theme.Panel.innerBorderWidth
        // Inset by w/2 so the stroke does not spill; radius shrinks by the same amount (concentric).
        let rect = bounds.insetBy(dx: w / 2, dy: w / 2)
        let r = Theme.radius(outer: Theme.Panel.cornerRadius, inset: w / 2)
        let path = ContinuousCorner.bezierPath(in: rect, radius: r)
        path.lineWidth = w
        Theme.Panel.innerBorderColor.setStroke()
        path.stroke()
    }
}
