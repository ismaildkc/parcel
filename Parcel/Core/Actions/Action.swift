import AppKit

// Actions are pure (no AX, no screen reads) so they stay unit-testable; only ActionRunner touches AX.

struct ActionContext {
    /// Current frame in AppKit coordinates.
    let window: NSRect
    /// Display containing the window's center.
    let display: Display
    /// All active displays in `NSScreen.screens` order.
    let displays: [Display]
    /// Last result applied to the same window, used for cycling.
    let lastResult: ActionResult?
}

/// `cycleIndex` is the applied variant for cycling actions.
struct ActionResult: Equatable {
    let actionID: String
    let frame: NSRect
    let cycleIndex: Int
}

protocol WindowAction {
    /// Stable id stored in shortcuts.json and used for cycle matching.
    var id: String { get }
    /// nil when not applicable (e.g. nextDisplay with one display).
    func resolve(_ context: ActionContext) -> ActionResult?
}

enum ActionCatalog {
    /// Preset name or `grid:…` id; nil if unrecognized.
    static func action(for id: String) -> WindowAction? {
        if let preset = Preset(rawValue: id) { return preset }
        return GridAction(id: id)
    }
}
