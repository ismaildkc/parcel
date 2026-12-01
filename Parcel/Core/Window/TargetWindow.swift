import AppKit
import ApplicationServices

/// The window to move. Overlay and Actions use this value type and never touch AX directly;
/// everything goes through `WindowService`.
struct TargetWindow {
    let axElement: AXUIElement
    let pid: pid_t
    /// May be empty.
    let title: String
    /// Owning app's icon, shown in the HUD.
    let icon: NSImage?
    /// Used for layout matching.
    var bundleID: String? = nil
}
