import SwiftUI

// 64×36 thumbnail for a Layouts row. Connected screens use their real arrangement; otherwise
// equal boxes side by side, with disconnected screens dashed. Windows are drawn from their
// saved 0…1 ratios inside their screen box.

private typealias T = SettingsTheme

struct LayoutThumbnail: View {
    let layout: Layout
    let activeDisplays: [Display]

    private static let gap: CGFloat = 2
    private static let displayRadius: CGFloat = 2

    var body: some View {
        Canvas { context, size in
            let boxes = Self.displayBoxes(for: layout, active: activeDisplays, in: CGRect(origin: .zero, size: size))
            for box in boxes {
                let path = Path(roundedRect: box.rect, cornerRadius: Self.displayRadius, style: .continuous)
                context.fill(path, with: .color(T.Colors.inset))
                let stroke = box.isConnected
                    ? StrokeStyle(lineWidth: 1)
                    : StrokeStyle(lineWidth: 1, dash: [2, 1.5])
                context.stroke(Path(roundedRect: box.rect.insetBy(dx: 0.5, dy: 0.5),
                                    cornerRadius: Self.displayRadius, style: .continuous),
                               with: .color(T.Colors.tertiary), style: stroke)

                // Ratios are AppKit-based (y up); SwiftUI y runs down, so top = 1 − y − height.
                let inner = box.rect.insetBy(dx: 1.5, dy: 1.5)
                for window in layout.windows where window.display == box.uuid {
                    let x = inner.minX + CGFloat(window.x) * inner.width
                    let top = inner.minY + CGFloat(1 - window.y - window.height) * inner.height
                    let rect = CGRect(x: x, y: top,
                                      width: CGFloat(window.width) * inner.width,
                                      height: CGFloat(window.height) * inner.height)
                        .intersection(inner)
                        .insetBy(dx: 0.5, dy: 0.5)
                    guard !rect.isNull, rect.width > 0, rect.height > 0 else { continue }
                    context.fill(Path(roundedRect: rect, cornerRadius: 1, style: .continuous),
                                 with: .color(T.Colors.accent.opacity(0.6)))
                }
            }
        }
        .frame(width: T.Metrics.thumbWidth, height: T.Metrics.thumbHeight)
        .accessibilityHidden(true)
    }

    private struct Box {
        let uuid: String
        let rect: CGRect
        let isConnected: Bool
    }

    /// Relative arrangement when all screens are connected, equal boxes otherwise.
    private static func displayBoxes(for layout: Layout, active: [Display], in bounds: CGRect) -> [Box] {
        let ids = layout.configuration.ids
        guard !ids.isEmpty else { return [] }
        let byID = Dictionary(active.map { ($0.id.uuid, $0) }, uniquingKeysWith: { first, _ in first })
        let frames = ids.compactMap { byID[$0]?.frame }

        if frames.count == ids.count, let union = frames.dropFirst().reduce(frames.first, { $0?.union($1) }),
           union.width > 0, union.height > 0 {
            // Fit the union into the box, keeping aspect ratio, centered.
            let scale = min(bounds.width / union.width, bounds.height / union.height)
            let offsetX = bounds.minX + (bounds.width - union.width * scale) / 2
            let offsetY = bounds.minY + (bounds.height - union.height * scale) / 2
            return zip(ids, frames).map { id, frame in
                // Flip AppKit y by measuring from the union's top.
                let rect = CGRect(x: offsetX + (frame.minX - union.minX) * scale,
                                  y: offsetY + (union.maxY - frame.maxY) * scale,
                                  width: frame.width * scale, height: frame.height * scale)
                    .insetBy(dx: gap / 2, dy: gap / 2)
                return Box(uuid: id, rect: rect, isConnected: true)
            }
        }

        // Equal 16:10 boxes side by side, vertically centered.
        let count = CGFloat(ids.count)
        let width = (bounds.width - gap * (count - 1)) / count
        let height = min(bounds.height, width * 10 / 16)
        let y = bounds.minY + (bounds.height - height) / 2
        return ids.enumerated().map { index, id in
            let rect = CGRect(x: bounds.minX + CGFloat(index) * (width + gap), y: y, width: width, height: height)
            return Box(uuid: id, rect: rect, isConnected: byID[id] != nil)
        }
    }
}
