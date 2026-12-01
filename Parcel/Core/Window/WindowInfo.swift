import AppKit

/// A window as seen by the layout engine: AX target, current frame and identity.
/// Pure engines (`LayoutEngine`) use only this and never touch AX.
struct WindowInfo {
    let window: TargetWindow
    /// Current frame in AppKit coordinates.
    let frame: NSRect
    /// Falls back to a pid string for processes without a bundle id.
    let bundleID: String
    var title: String { window.title }
}
