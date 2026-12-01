import Foundation

// Ids are for storage only; the UI always shows a name and an SF Symbol.

extension Preset {
    var displayName: String {
        switch self {
        case .leftHalf:        return "Left Half"
        case .rightHalf:       return "Right Half"
        case .topHalf:         return "Top Half"
        case .bottomHalf:      return "Bottom Half"
        case .maximize:        return "Maximize"
        case .almostMaximize:  return "Almost Maximize"
        case .center:          return "Center"
        case .leftThird:       return "Left Third"
        case .centerThird:     return "Center Third"
        case .rightThird:      return "Right Third"
        case .leftTwoThirds:   return "Left Two Thirds"
        case .rightTwoThirds:  return "Right Two Thirds"
        case .topLeft:         return "Top Left"
        case .topRight:        return "Top Right"
        case .bottomLeft:      return "Bottom Left"
        case .bottomRight:     return "Bottom Right"
        case .nextDisplay:     return "Next Display"
        case .previousDisplay: return "Previous Display"
        }
    }

    /// SF Symbols available on macOS 14.
    var symbolName: String {
        switch self {
        case .leftHalf:        return "rectangle.lefthalf.filled"
        case .rightHalf:       return "rectangle.righthalf.filled"
        case .topHalf:         return "rectangle.tophalf.filled"
        case .bottomHalf:      return "rectangle.bottomhalf.filled"
        case .maximize:        return "arrow.up.left.and.arrow.down.right"
        case .almostMaximize:  return "rectangle.inset.filled"
        case .center:          return "rectangle.center.inset.filled"
        case .leftThird:       return "rectangle.leadingthird.inset.filled"
        case .centerThird:     return "rectangle.center.inset.filled"
        case .rightThird:      return "rectangle.trailingthird.inset.filled"
        case .leftTwoThirds:   return "rectangle.lefthalf.inset.filled"
        case .rightTwoThirds:  return "rectangle.righthalf.inset.filled"
        case .topLeft:         return "rectangle.inset.topleft.filled"
        case .topRight:        return "rectangle.inset.topright.filled"
        case .bottomLeft:      return "rectangle.inset.bottomleft.filled"
        case .bottomRight:     return "rectangle.inset.bottomright.filled"
        case .nextDisplay:     return "display.2"
        case .previousDisplay: return "display"
        }
    }
}

enum ActionPresentation {
    /// Grid ids become "Grid 6×4 · rows 1–2 · cols 4–6" (1-based). Unknown ids are returned
    /// as-is so a broken entry stays visible.
    static func name(for id: String) -> String {
        if let preset = Preset(rawValue: id) { return preset.displayName }
        if let grid = GridAction(id: id) {
            let rows = grid.selection.rows
            let cols = grid.selection.cols
            return "Grid \(grid.base.cols)×\(grid.base.rows)"
                + " · rows \(rows.lowerBound + 1)–\(rows.upperBound + 1)"
                + " · cols \(cols.lowerBound + 1)–\(cols.upperBound + 1)"
        }
        return id
    }

    static func symbol(for id: String) -> String {
        if let preset = Preset(rawValue: id) { return preset.symbolName }
        if GridAction(id: id) != nil { return "square.grid.3x3" }
        return "questionmark.square"
    }

    static let allPresets: [(id: String, name: String, symbol: String)] =
        Preset.allCases.map { (id: $0.id, name: $0.displayName, symbol: $0.symbolName) }
}
