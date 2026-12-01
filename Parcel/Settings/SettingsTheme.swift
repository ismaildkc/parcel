import AppKit
import SwiftUI

// Single visual source for the settings window; views under Settings/ never hard-code numbers or colors.
enum SettingsTheme {

    // MARK: Colors (light/dark adaptive)

    enum Colors {
        /// Warm neutral surfaces (R ≥ G ≥ B); cards use a fill step instead of a border.
        static let canvas = adaptive(dark: 0x1C1B1A, light: 0xF3F0EA)
        static let surface = adaptive(dark: 0x262524, light: 0xFBF9F5)
        static let inset = adaptive(dark: 0x302E2C, light: 0xEAE6DF)
        static let hairline = Color(nsColor: NSColor(name: nil) { appearance in
            appearance.isDark ? NSColor.white.withAlphaComponent(0.08)
                              : NSColor.black.withAlphaComponent(0.08)
        })
        /// Legacy alias for `hairline`.
        static let border = hairline

        /// Text uses system semantic colors; the only accent is the system accent, for state and selection.
        static let text = Color(nsColor: .labelColor)
        static let secondary = Color(nsColor: .secondaryLabelColor)
        static let tertiary = Color(nsColor: .tertiaryLabelColor)
        static let accent = Color(nsColor: .controlAccentColor)
        static let accentTint = Color(nsColor: NSColor(name: nil) { appearance in
            NSColor.controlAccentColor.withAlphaComponent(appearance.isDark ? 0.16 : 0.12)
        })
        /// Errors use text and outline only, no fill.
        static let danger = Color(nsColor: .systemRed)

        /// Stage box and mini HUD colors are theme-independent: they show the HUD's own dark world.
        static let stageTop = Color(nsColor: NSColor(hex: 0x3B3F48))
        static let stageBottom = Color(nsColor: NSColor(hex: 0x1F2228))

        static let hudText = Color(nsColor: NSColor(hex: 0xECE9E3))
        static let hudSecondary = Color(nsColor: NSColor(hex: 0xECE9E3).withAlphaComponent(0.55))

        /// Physical keycap: subtle top-to-bottom gradient, top highlight and a 1pt bottom shadow.
        static let keycapTop = adaptive(dark: 0x363431, light: 0xF6F3EE)
        static let keycapBottom = adaptive(dark: 0x2A2826, light: 0xE6E1D9)
        static let keycapHighlight = Color(nsColor: NSColor(name: nil) { appearance in
            NSColor.white.withAlphaComponent(appearance.isDark ? 0.07 : 0.75)
        })
        static let keycapShadow = Color(nsColor: NSColor(name: nil) { appearance in
            NSColor.black.withAlphaComponent(appearance.isDark ? 0.45 : 0.14)
        })
        static let softShadow = Color(nsColor: NSColor(name: nil) { appearance in
            NSColor.black.withAlphaComponent(appearance.isDark ? 0.35 : 0.10)
        })
        static let stageCaption = Color.white.opacity(0.55)

        private static func adaptive(dark: UInt32, light: UInt32) -> Color {
            Color(nsColor: NSColor(name: nil) { appearance in
                appearance.isDark ? NSColor(hex: dark) : NSColor(hex: light)
            })
        }
    }

    // MARK: Metrics (multiples of 4)

    enum Metrics {
        static let grid: CGFloat = 8

        static let radiusWindow: CGFloat = 10
        static let radiusCard: CGFloat = 12
        static let radiusRow: CGFloat = 8
        static let radiusChip: CGFloat = 6

        /// Forwards to `Theme.radius` so the concentric rule lives in one place.
        static func radius(outer: CGFloat, inset: CGFloat) -> CGFloat {
            Theme.radius(outer: outer, inset: inset)
        }

        /// Minimum content size of the settings window (SettingsWindowController uses the same numbers).
        static let windowMinWidth: CGFloat = 760
        static let windowMinHeight: CGFloat = 620

        static let pagePadding: CGFloat = 24
        /// Clears the traffic lights; shared by the sidebar and the page so their first rows align.
        static let pageTopPadding: CGFloat = 40
        /// Vertical rhythm on a page: title → first card, group title → its card, group → group.
        static let titleGap: CGFloat = 12
        static let groupTitleGap: CGFloat = 12
        static let groupGap: CGFloat = 20

        static let sidebarWidth: CGFloat = 180
        static let sidebarRowHeight: CGFloat = 32

        static let rowMinHeight: CGFloat = 44
        static let rowPaddingH: CGFloat = 16
        static let rowGap: CGFloat = 12

        static let chipHeight: CGFloat = 24
        static let chipSpacing: CGFloat = 4

        static let iconSize: CGFloat = 16
        static let sidebarIconSize: CGFloat = 16
        static let sidebarBrandIconSize: CGFloat = 40
        static let sidebarBrandRowHeight: CGFloat = 44
        /// App icons carry ~10% transparent margin; this pulls the artwork's edge onto the nav icon column.
        static let sidebarBrandIconInset: CGFloat = -4
        static let iconButtonSize: CGFloat = 28
        static let iconButtonGlyph: CGFloat = 13
        static let infoIconSize: CGFloat = 12

        static let buttonHeight: CGFloat = 28
        static let buttonPaddingH: CGFloat = 12

        static let segmentInset: CGFloat = 2
        /// 8, not 12: the five grid presets must fit the column next to the preview.
        static let segmentPaddingH: CGFloat = 8

        /// Natural (HUD-size) width of the General page preview, and how much it is scaled down.
        static let hudPreviewWidth: CGFloat = 250
        static let hudPreviewScale: CGFloat = 0.64
        static let aboutIconSize: CGFloat = 64
        static let thumbWidth: CGFloat = 64
        static let thumbHeight: CGFloat = 36
        static let emptyIconSize: CGFloat = 28

        static let hairlineWidth: CGFloat = 1
        /// Legacy alias.
        static let borderWidth: CGFloat = hairlineWidth

        /// Datasheet layout; section headers have more space above than below.
        static let sheetKeyColumn: CGFloat = 180
        static let sheetRowMinHeight: CGFloat = 48
        static let sheetRowPaddingH: CGFloat = 8
        static let sheetSectionTop: CGFloat = 28
        static let sheetSectionBottom: CGFloat = 6

        static let stagePaddingV: CGFloat = 28
        static let stagePaddingH: CGFloat = 24
        /// Compact stage: the box that hugs the HUD preview inside the General page's grid card.
        static let stagePaddingCompact: CGFloat = 10

        /// Grid card on the General page: preview on the left, controls on the right.
        static let heroPadding: CGFloat = 12
        static let heroColumnGap: CGFloat = 16
    }

    // MARK: Fonts (system font only; semibold only for titles and names)

    enum Fonts {
        static let pageTitle: Font = .system(size: 20, weight: .semibold)
        static let lede: Font = .system(size: 14)
        static let groupTitle: Font = .system(size: 13, weight: .medium)
        static let row: Font = .system(size: 13)
        static let rowSubtitle: Font = .system(size: 11)
        static let caption: Font = .system(size: 11)
        static let sheetKey: Font = .system(size: 14)
        static let sheetValue: Font = .system(size: 14, weight: .medium, design: .monospaced)
        static let keycap: Font = .system(size: 12, weight: .medium, design: .monospaced)
        static let button: Font = .system(size: 12, weight: .medium)
        /// Segmented control labels: system font, so only keycaps and readouts are monospaced.
        static let segment: Font = .system(size: 12, weight: .medium)
        static let sidebar: Font = .system(size: 13, weight: .medium)
        static let sidebarTitle: Font = .system(size: 17, weight: .semibold)
        static let aboutName: Font = .system(size: 18, weight: .semibold)
        static let version: Font = .system(size: 12, weight: .medium, design: .monospaced)
        static let hudTitle: Font = .system(size: 13, weight: .medium)
        static let hudSubtitle: Font = .system(size: 11)
        static let readout: Font = .system(size: 28, weight: .medium, design: .monospaced)
    }

    // MARK: Opacity steps

    enum Opacity {
        static let tint: Double = 0.12
        /// Hover is 4% of the text color; plain buttonStyle does not dim disabled controls itself.
        static let hover: Double = 0.04
        static let disabled: Double = 0.4
    }

    // MARK: Motion

    enum Motion {
        /// 150ms ease-out for transitions only; hover is instant. 0 with Reduce Motion.
        static var duration: Double {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.15
        }
    }
}

private extension NSAppearance {
    /// `bestMatch` also classifies vibrant and high-contrast variants correctly.
    var isDark: Bool {
        bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}

private extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
