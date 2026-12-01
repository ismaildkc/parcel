import AppKit
import ApplicationServices

// All coordinate conversion happens in this file only.
// Every NSRect passed in or out is in AppKit coordinates (bottom-left origin, primary-screen based);
// AX coordinates (top-left origin) appear only inside toAX/fromAX.
enum WindowService {
    enum Error: Swift.Error {
        case notTrusted
        case noFocusedWindow
        case ax(AXError)
    }

    /// `CGWindowListCopyWindowInfo` output reduced to the three fields Parcel needs.
    /// `frame` is in AppKit coordinates. Kept as a plain type so filtering can be unit tested without permissions.
    struct CGEntry: Equatable {
        let pid: pid_t
        let layer: Int
        let frame: NSRect
    }

    // MARK: - AX timeouts

    /// System-wide AX messaging timeout (s). The default is ~6 s, and AX calls are synchronous on the
    /// main thread, so a hung app would freeze Parcel for seconds. Set on the system-wide element,
    /// it becomes the default for every AX call in this process.
    private static let systemWideTimeout: Float = 0.5
    /// Shorter timeout for app elements: listing windows makes several calls per app,
    /// and one hung app should not stall the whole list.
    private static let appTimeout: Float = 0.25

    /// Lazy `static let` runs once, thread-safely, on first AX use.
    private static let configureTimeoutsOnce: Void = {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), systemWideTimeout)
    }()

    /// The only way app elements are created, so they always get the short timeout.
    private static func axApplication(_ pid: pid_t) -> AXUIElement {
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, appTimeout)
        return axApp
    }

    /// Focused window of the frontmost app.
    static func focusedWindow() throws -> TargetWindow {
        _ = configureTimeoutsOnce
        guard AXIsProcessTrusted() else { throw Error.notTrusted }

        guard let app = NSWorkspace.shared.frontmostApplication else {
            throw Error.noFocusedWindow
        }
        // Parcel itself (e.g. the settings window) is never a target.
        guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            throw Error.noFocusedWindow
        }

        let pid = app.processIdentifier
        let axApp = axApplication(pid)

        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &value)
        guard err == .success else { throw Error.ax(err) }

        // AX returns an untyped CFTypeRef; check the type id before force-casting.
        guard let raw = value, CFGetTypeID(raw) == AXUIElementGetTypeID() else {
            throw Error.noFocusedWindow
        }
        let window = raw as! AXUIElement

        return TargetWindow(axElement: window, pid: pid, title: axTitle(window), icon: app.icon,
                            bundleID: app.bundleIdentifier)
    }

    static func frame(of window: TargetWindow) throws -> NSRect {
        _ = configureTimeoutsOnce
        return try axFrame(window.axElement, primaryScreenHeight: primaryScreenHeight())
    }

    /// Standard, non-minimized windows on the display, front to back. Excludes Parcel.
    ///
    /// Combines two sources:
    ///   - `CGWindowListCopyWindowInfo` gives global z-order, owner pid and bounds without Screen Recording.
    ///     Only those fields are read; `kCGWindowName` is deliberately not.
    ///   - AX (`kAXWindowsAttribute`) gives the movable elements, but without z-order across apps.
    /// Matching is by frame (±1pt) because titles are unreliable on both sides. Only layer 0 is used:
    /// menus, Dock, status bar, notifications and our own overlay live on higher layers.
    static func windows(on display: Display) throws -> [TargetWindow] {
        _ = configureTimeoutsOnce
        return try collectWindows(displayFrame: display.frame, includeIcon: true) { $0.intersects(display.frame) }
            .map(\.window)
    }

    /// Filters CG entries, preserving order. Edges under 50pt are menus, tooltips and status items.
    static func candidates(from entries: [CGEntry], displayFrame: NSRect, ownPid: pid_t) -> [CGEntry] {
        entries.filter { entry in
            entry.pid != ownPid
                && entry.layer == 0
                && entry.frame.width >= 50
                && entry.frame.height >= 50
                && displayFrame.intersects(entry.frame)
        }
    }

    /// True if every edge differs by at most `tolerance` pt. CG and AX can disagree by fractions or 1pt
    /// (Retina scaling, shadows), so exact equality is unreliable.
    static func framesMatch(_ a: NSRect, _ b: NSRect, tolerance: CGFloat = 1) -> Bool {
        abs(a.minX - b.minX) <= tolerance
            && abs(a.minY - b.minY) <= tolerance
            && abs(a.maxX - b.maxX) <= tolerance
            && abs(a.maxY - b.maxY) <= tolerance
    }

    /// Standard, non-minimized windows on ALL displays, front to back, with bundle id and frame.
    /// Same method as `windows(on:)` without a display filter; used for saving/restoring layouts.
    static func visibleWindows() throws -> [WindowInfo] {
        _ = configureTimeoutsOnce
        // `candidates` needs a display frame; the union of all screens keeps every window.
        let union = NSScreen.screens.reduce(NSRect.null) { $0.union($1.frame) }
        // Layouts never show icons, so skip creating an NSImage per window.
        return try collectWindows(displayFrame: union, includeIcon: false) { _ in true }
    }

    /// Shared core of `windows(on:)` and `visibleWindows()`: CG list plus AX matching.
    private static func collectWindows(displayFrame: NSRect, includeIcon: Bool,
                                       filter: (NSRect) -> Bool) throws -> [WindowInfo] {
        guard AXIsProcessTrusted() else { throw Error.notTrusted }

        let screenHeight = primaryScreenHeight()
        let ownPid = ProcessInfo.processInfo.processIdentifier

        // CG list order is z-order (front to back) and is preserved.
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let infoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var entries: [CGEntry] = []
        for info in infoList {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            // CG bounds are top-left based like AX, so the same conversion applies.
            entries.append(CGEntry(pid: pid, layer: layer, frame: fromAX(bounds, primaryScreenHeight: screenHeight)))
        }
        let filtered = candidates(from: entries, displayFrame: displayFrame, ownPid: ownPid)
            .filter { filter($0.frame) }

        // AX windows are fetched once per pid. `used` keeps two same-sized windows
        // (e.g. two identical Terminals) from matching the same element.
        struct AXCandidate {
            let element: AXUIElement
            let frame: NSRect
            var used: Bool
        }
        var cache: [pid_t: [AXCandidate]] = [:]
        var apps: [pid_t: NSRunningApplication?] = [:]
        var result: [WindowInfo] = []

        for entry in filtered {
            if cache[entry.pid] == nil {
                // A hung app (timeout) yields an empty list, so only that app is skipped.
                cache[entry.pid] = axStandardWindows(pid: entry.pid, primaryScreenHeight: screenHeight)
                    .map { AXCandidate(element: $0.element, frame: $0.frame, used: false) }
            }
            guard let list = cache[entry.pid],
                  let index = list.firstIndex(where: { !$0.used && framesMatch($0.frame, entry.frame) }) else {
                // Visible in CG but no standard AX window (palette, sheet, ...): skip.
                continue
            }
            cache[entry.pid]?[index].used = true

            if apps[entry.pid] == nil {
                apps[entry.pid] = .some(NSRunningApplication(processIdentifier: entry.pid))
            }
            let app = apps[entry.pid] ?? nil
            let element = list[index].element
            let bundleID = app?.bundleIdentifier
            let window = TargetWindow(axElement: element, pid: entry.pid, title: axTitle(element),
                                      icon: includeIcon ? app?.icon : nil, bundleID: bundleID)
            // Processes without a bundle fall back to the pid so layout matching stays deterministic.
            result.append(WindowInfo(window: window, frame: list[index].frame,
                                     bundleID: bundleID ?? "pid:\(entry.pid)"))
        }
        return result
    }

    /// Moves and resizes the window to `frame` (AppKit coordinates).
    /// Returns the ACTUAL frame read back from AX, which may differ (e.g. due to min size).
    @discardableResult
    static func setFrame(_ window: TargetWindow, to frame: NSRect) throws -> NSRect {
        _ = configureTimeoutsOnce
        let axRect = toAX(frame, primaryScreenHeight: primaryScreenHeight())
        var position = axRect.origin
        var size = axRect.size

        guard let posValue = AXValueCreate(.cgPoint, &position),
              let sizeValue = AXValueCreate(.cgSize, &size) else {
            throw Error.ax(.failure)
        }

        // Position, size, then position again: some apps clamp the position to the screen while the
        // window still has its old size, and Electron/Java apply size late. The second pass fixes that.
        try setAXValue(window.axElement, kAXPositionAttribute, posValue)
        try setAXValue(window.axElement, kAXSizeAttribute, sizeValue)
        try setAXValue(window.axElement, kAXPositionAttribute, posValue)

        // A successful AX set does not mean the frame was applied: apps enforce min/max sizes and
        // Electron applies size on the next run loop. Callers need the real frame, so read it back.
        return try Self.frame(of: window) // `Self` because the `frame` parameter shadows the static func.
    }

    /// AppKit (bottom-left origin) → AX (top-left origin). `primaryScreenHeight` is a parameter for testability.
    static func toAX(_ rect: NSRect, primaryScreenHeight: CGFloat) -> CGRect {
        // y grows upward in AppKit and downward in AX; both are relative to the primary screen,
        // so the top edge's distance from the screen top is height - maxY. x is unchanged.
        return CGRect(
            x: rect.minX,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// AX (top-left origin) → AppKit (bottom-left origin).
    static func fromAX(_ rect: CGRect, primaryScreenHeight: CGFloat) -> NSRect {
        // Inverse: in AX minY is the top edge, so the AppKit bottom edge is height - top - windowHeight.
        return NSRect(
            x: rect.minX,
            y: primaryScreenHeight - rect.minY - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    // MARK: - Private

    /// Height of the primary screen, the origin reference for both AppKit and AX.
    private static func primaryScreenHeight() -> CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    private static func axFrame(_ element: AXUIElement, primaryScreenHeight: CGFloat) throws -> NSRect {
        var point = CGPoint.zero
        var size = CGSize.zero

        let posValue = try copyAXValue(element, kAXPositionAttribute)
        guard AXValueGetValue(posValue, .cgPoint, &point) else { throw Error.ax(.failure) }

        let sizeValue = try copyAXValue(element, kAXSizeAttribute)
        guard AXValueGetValue(sizeValue, .cgSize, &size) else { throw Error.ax(.failure) }

        let axRect = CGRect(origin: point, size: size)
        return fromAX(axRect, primaryScreenHeight: primaryScreenHeight)
    }

    /// Window title, or an empty string if unreadable (informational only, not an error).
    private static func axTitle(_ element: AXUIElement) -> String {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &value) == .success,
              let title = value as? String else {
            return ""
        }
        return title
    }

    /// The app's standard (`kAXStandardWindowSubrole`) windows with their frames.
    /// Unreadable windows are skipped; if the app does not respond (timeout) the list is empty.
    /// Minimized windows are dropped explicitly: AX still lists them with their old frame, which could
    /// match a visible window of the same size (one extra IPC per window, by design).
    private static func axStandardWindows(pid: pid_t, primaryScreenHeight: CGFloat) -> [(element: AXUIElement, frame: NSRect)] {
        let axApp = axApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value) == .success,
              let items = value as? [AnyObject] else {
            return []
        }

        var windows: [(element: AXUIElement, frame: NSRect)] = []
        for item in items {
            guard CFGetTypeID(item) == AXUIElementGetTypeID() else { continue }
            let element = item as! AXUIElement

            var subroleValue: CFTypeRef?
            let subroleErr = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleValue)
            // One unreadable window skips only that window; the app timeout bounds the wait.
            guard subroleErr == .success,
                  let subrole = subroleValue as? String, subrole == kAXStandardWindowSubrole else {
                continue
            }

            var minimizedValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &minimizedValue) == .success,
               (minimizedValue as? Bool) == true {
                continue
            }

            do {
                let frame = try axFrame(element, primaryScreenHeight: primaryScreenHeight)
                windows.append((element: element, frame: frame))
            } catch {
                continue
            }
        }
        return windows
    }

    /// Reads an attribute as AXValue; throws `.failure` on type mismatch.
    private static func copyAXValue(_ element: AXUIElement, _ attribute: String) throws -> AXValue {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard err == .success else { throw Error.ax(err) }
        guard let raw = value, CFGetTypeID(raw) == AXValueGetTypeID() else {
            throw Error.ax(.failure)
        }
        return raw as! AXValue
    }

    /// Raises the window within its app and activates the app, so a background window
    /// picked with Tab in the HUD is visible after it moves. Both are no-ops if already in front.
    static func raise(_ window: TargetWindow) throws {
        _ = configureTimeoutsOnce
        let err = AXUIElementPerformAction(window.axElement, kAXRaiseAction as CFString)
        guard err == .success else { throw Error.ax(err) }
        NSRunningApplication(processIdentifier: window.pid)?.activate()
    }

    private static func setAXValue(_ element: AXUIElement, _ attribute: String, _ value: AXValue) throws {
        let err = AXUIElementSetAttributeValue(element, attribute as CFString, value)
        guard err == .success else { throw Error.ax(err) }
    }
}
