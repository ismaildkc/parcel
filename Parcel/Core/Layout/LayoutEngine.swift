import AppKit

// Pure computation with no AX or screen reads, so it can be unit tested.
enum LayoutEngine {
    struct Placement: Equatable {
        let window: TargetWindow
        let frame: NSRect

        static func == (lhs: Placement, rhs: Placement) -> Bool {
            lhs.window.pid == rhs.window.pid && lhs.window.title == rhs.window.title && lhs.frame == rhs.frame
        }
    }

    /// Builds a layout from the current windows, relative to the display containing each window's center.
    /// Windows on no display are skipped.
    static func snapshot(windows: [WindowInfo], displays: [Display], now: Date = Date()) -> Layout {
        var placements: [WindowPlacement] = []
        placements.reserveCapacity(windows.count)

        for info in windows {
            // Uses the full `frame`, not visibleFrame, so a window overlapping the menu bar still counts.
            guard let display = displayContaining(info.frame, in: displays) else { continue }
            let vf = display.visibleFrame
            guard vf.width > 0, vf.height > 0 else { continue }

            // Fractions of visibleFrame keep the relative position across resolution changes.
            placements.append(WindowPlacement(
                bundleID: info.bundleID,
                title: info.title,
                display: display.id.uuid,
                x: (info.frame.minX - vf.minX) / vf.width,
                y: (info.frame.minY - vf.minY) / vf.height,
                width: info.frame.width / vf.width,
                height: info.frame.height / vf.height
            ))
        }

        return Layout(
            configuration: DisplayConfigurationKey(ids: displays.map { $0.id.uuid }),
            savedAt: now,
            windows: placements
        )
    }

    /// Maps a saved layout onto current windows, within each bundle id: exact title matches first,
    /// then the rest in order. Entries for disconnected displays are skipped.
    static func plan(layout: Layout, windows: [WindowInfo], displays: [Display]) -> [Placement] {
        let displayByID = Dictionary(displays.map { ($0.id.uuid, $0) }, uniquingKeysWith: { first, _ in first })

        // Grouping by dictionary loses order, so keep each entry's index and sort at the end.
        var placementsByBundle: [String: [(index: Int, placement: WindowPlacement)]] = [:]
        for (i, p) in layout.windows.enumerated() {
            placementsByBundle[p.bundleID, default: []].append((i, p))
        }
        var windowsByBundle: [String: [WindowInfo]] = [:]
        for w in windows {
            windowsByBundle[w.bundleID, default: []].append(w)
        }

        var results: [(index: Int, placement: Placement)] = []

        for (bundleID, saved) in placementsByBundle {
            guard let current = windowsByBundle[bundleID], !current.isEmpty else { continue }

            // Pass 1 pairs exact non-empty titles, so windows that swapped places still return to their own spots.
            // Pass 2 pairs the leftovers in order, for untitled or renamed windows.
            var usedWindows = Set<Int>()               // indices into `current`
            var pairs: [(entry: (index: Int, placement: WindowPlacement), window: WindowInfo)] = []
            var unmatchedEntries: [(index: Int, placement: WindowPlacement)] = []

            for entry in saved {
                let title = entry.placement.title
                if !title.isEmpty,
                   let wi = current.indices.first(where: { !usedWindows.contains($0) && current[$0].title == title }) {
                    usedWindows.insert(wi)
                    pairs.append((entry, current[wi]))
                } else {
                    unmatchedEntries.append(entry)
                }
            }

            let remainingWindows = current.indices.filter { !usedWindows.contains($0) }.map { current[$0] }
            for (entry, window) in zip(unmatchedEntries, remainingWindows) {
                pairs.append((entry, window))
            }

            for (entry, window) in pairs {
                guard let display = displayByID[entry.placement.display] else { continue }
                let frame = frame(for: entry.placement, on: display)
                results.append((entry.index, Placement(window: window.window, frame: frame)))
            }
        }

        return results.sorted { $0.index < $1.index }.map { $0.placement }
    }

    // MARK: - Private

    private static func displayContaining(_ frame: NSRect, in displays: [Display]) -> Display? {
        let center = NSPoint(x: frame.midX, y: frame.midY)
        return displays.first { $0.frame.contains(center) }
    }

    /// Inverse of `snapshot`. Each edge is rounded separately so neighbouring windows share edges exactly.
    private static func frame(for p: WindowPlacement, on display: Display) -> NSRect {
        let vf = display.visibleFrame
        let left   = (vf.minX + p.x * vf.width).rounded()
        let right  = (vf.minX + (p.x + p.width) * vf.width).rounded()
        let bottom = (vf.minY + p.y * vf.height).rounded()
        let top    = (vf.minY + (p.y + p.height) * vf.height).rounded()
        return NSRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }
}
