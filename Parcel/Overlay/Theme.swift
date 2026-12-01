import AppKit

// Single visual source for the overlay: colors, sizes, radii and durations live here, never as
// literals in view code. Sizes on an 8pt grid; the only accent is the system accent color.
enum Theme {
    static var accent: NSColor { .controlAccentColor }

    // MARK: Corners

    /// Concentric corners (Apple HIG): a shape inset inside another uses outer radius − inset,
    /// otherwise the inner corner looks bloated. Minimum 2, smaller reads as a sharp corner.
    static func radius(outer: CGFloat, inset: CGFloat) -> CGFloat {
        max(outer - inset, 2)
    }

    // MARK: Panel (glass surface)

    enum Panel {
        static let cornerRadius: CGFloat = 12
        static let padding: CGFloat = 16
        static let innerBorderWidth: CGFloat = 1
        static let innerBorderColor = NSColor.white.withAlphaComponent(0.08)
        /// Shadow for the offscreen render; the live panel uses the system shadow.
        static let shadowRadius: CGFloat = 24
        static let shadowAlpha: CGFloat = 0.35
        /// Fraction of the screen's visibleFrame width, clamped to minWidth…maxWidth.
        static let widthRatio: CGFloat = 0.28
        static let minWidth: CGFloat = 280
        static let maxWidth: CGFloat = 560
    }

    // MARK: Header (icon + window title + screen name)

    enum Header {
        static let iconSize: CGFloat = 36
        static let iconTextGap: CGFloat = 10
        /// Medium, not semibold: semibold looks heavy on dark glass.
        static let titleFont = NSFont.systemFont(ofSize: 13, weight: .medium)
        static let subtitleFont = NSFont.systemFont(ofSize: 11, weight: .regular)
        static let rowGap: CGFloat = 2
    }

    // MARK: Grid

    enum Grid {
        /// Split evenly around each cell.
        static let cellGap: CGFloat = 2
        static let cellRadius: CGFloat = 3
        static let cellFill = NSColor.white.withAlphaComponent(0.08)
        static let cellHover = NSColor.white.withAlphaComponent(0.16)
        /// Selection has two layers: a faint block (filling the gaps) under denser per-cell fills,
        /// so the gaps read as thin lines and the selected cell count stays visible.
        static var selectionFill: NSColor { accent.withAlphaComponent(0.12) }
        static var selectedCellFill: NSColor { accent.withAlphaComponent(0.42) }
        static var selectionStroke: NSColor { accent }
        static let selectionStrokeWidth: CGFloat = 1
        /// The selection block wraps the cells' outer edge, so its radius is cell radius + gap
        /// (the concentric rule read in reverse).
        static let selectionRadius: CGFloat = cellRadius + cellGap
        static let topGap: CGFloat = 12
        /// Grid alpha on this panel while a drag is active on another screen.
        static let dimmedAlpha: CGFloat = 0.5
    }

    // MARK: Footer hints (keycap + label items)

    enum Footer {
        struct Hint {
            let key: String
            let label: String
        }

        static let hints = [
            Hint(key: "⌘", label: "+2"),
            Hint(key: "⌥", label: "+3"),
            Hint(key: "esc", label: "close"),
        ]

        static let keycapHeight: CGFloat = 18
        static let keycapMinWidth: CGFloat = 18
        static let keycapPaddingX: CGFloat = 4
        static let keycapRadius: CGFloat = 4
        static let keycapFill = NSColor.white.withAlphaComponent(0.13)
        static let keycapFont = NSFont.systemFont(ofSize: 11, weight: .medium)
        static let keycapTextColor = NSColor.white
        static let labelFont = NSFont.systemFont(ofSize: 11, weight: .regular)
        static let labelColor = NSColor.white.withAlphaComponent(0.62)
        static let keyLabelGap: CGFloat = 4
        static let itemGap: CGFloat = 16
        static let height: CGFloat = 18
        static let topGap: CGFloat = 12
    }

    // MARK: On-screen preview rectangle

    enum Preview {
        static var fill: NSColor { accent.withAlphaComponent(0.35) }
        static var stroke: NSColor { accent.withAlphaComponent(0.90) }
        static let strokeWidth: CGFloat = 2
        /// Matches macOS window corners.
        static let cornerRadius: CGFloat = 10
        static let warningFill = NSColor.systemYellow.withAlphaComponent(0.18)
        static let warningStroke = NSColor.systemYellow.withAlphaComponent(0.95)
        static let warningStrokeWidth: CGFloat = 2
        static var hoverFill: NSColor { accent.withAlphaComponent(0.12) }
        static var hoverStroke: NSColor { accent.withAlphaComponent(0.40) }
        static let hoverStrokeWidth: CGFloat = 1
    }

    // MARK: Transient feedback

    enum Feedback {
        /// How long the warning rectangle stays on screen.
        static let duration: TimeInterval = 1.0
    }

    // MARK: Motion (open/close only)

    enum Motion {
        /// All durations drop to 0 when Reduce Motion is on; closing is shorter than opening.
        static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        static var fadeIn: TimeInterval { reduceMotion ? 0 : 0.12 }
        static var fadeOut: TimeInterval { reduceMotion ? 0 : 0.08 }
        static var rise: CGFloat { reduceMotion ? 0 : 4 }
    }

    // MARK: Offscreen render (`--render-hud`)

    /// Uses a flat fill instead of NSVisualEffectView: vibrancy does not draw without the
    /// window server and would be blank in the PNG.
    static var offscreenRendering = false
    static let offscreenPanelFill = NSColor(white: 0.12, alpha: 0.92)
}
