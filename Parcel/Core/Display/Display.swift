import AppKit

/// Persistent display identity from `CGDisplayCreateUUIDFromDisplayID`.
/// Layouts and settings store this, never the NSScreen index or CGDirectDisplayID.
struct DisplayID: Hashable, Codable {
    let uuid: String
}

/// Snapshot of a display when the HUD opens. Rebuilt whenever the screen configuration changes.
struct Display {
    let id: DisplayID
    let screen: NSScreen
    /// `NSScreen.localizedName`, shown in the HUD title.
    let name: String
    /// Full screen area (AppKit coordinates, primary-screen based).
    let frame: NSRect
    /// Area without menu bar and Dock; window math uses this.
    let visibleFrame: NSRect
    /// The screen with the menu bar (`NSScreen.screens.first`).
    let isPrimary: Bool
}
