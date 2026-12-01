import AppKit

// Stateless: observers subscribe to `didChangeNotification` only while they need it (zero idle cost).
// No cache, since `NSScreen.screens` is cheap and a cache would go stale on monitor hot-plug.
enum DisplayService {
    static let didChangeNotification = NSApplication.didChangeScreenParametersNotification

    /// All connected, active displays. The first is the primary screen (`NSScreen.screens` order).
    static func activeDisplays() -> [Display] {
        let screens = NSScreen.screens
        let primary = screens.first
        return screens.compactMap { screen in
            guard let id = displayID(for: screen) else { return nil }
            return Display(
                id: id,
                screen: screen,
                name: screen.localizedName,
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                isPrimary: screen == primary
            )
        }
    }

    /// Persistent identity of the screen: `NSScreenNumber` → CGDirectDisplayID → UUID.
    /// Nil if no UUID can be created (e.g. virtual/mirrored display).
    static func displayID(for screen: NSScreen) -> DisplayID? {
        // UUID, not index: screen order and CGDirectDisplayID can change on every reconnect,
        // while the UUID belongs to the monitor itself.
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let number = screen.deviceDescription[key] as? NSNumber else { return nil }
        let displayID = CGDirectDisplayID(number.uint32Value)

        // A "Create" CF function returns ownership, so `takeRetainedValue` hands it to ARC.
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
            return nil
        }
        guard let string = CFUUIDCreateString(nil, uuid) else { return nil }
        return DisplayID(uuid: string as String)
    }

    static func display(for id: DisplayID) -> Display? {
        activeDisplays().first { $0.id == id }
    }

    /// Display containing the point (AppKit coordinates), or the primary display if none does.
    static func display(containing point: NSPoint) -> Display? {
        let displays = activeDisplays()
        return displays.first { $0.frame.contains(point) } ?? displays.first
    }
}
