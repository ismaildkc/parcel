import AppKit
import SwiftUI

// Shared building blocks for the settings pages. All colors, sizes and fonts come from
// SettingsTheme; corners are `.continuous`, nested corners use `Metrics.radius(outer:inset:)`.

private typealias T = SettingsTheme

private func rounded(_ radius: CGFloat) -> RoundedRectangle {
    RoundedRectangle(cornerRadius: radius, style: .continuous)
}

// MARK: - Page heading

struct PageHeading<Trailing: View>: View {
    let title: String
    let lede: String?
    let trailing: Trailing

    init(title: String, lede: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.lede = lede
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: T.Metrics.rowGap) {
            VStack(alignment: .leading, spacing: T.Metrics.grid / 2) {
                Text(title)
                    .font(T.Fonts.pageTitle)
                    .foregroundStyle(T.Colors.text)
                if let lede {
                    Text(lede)
                        .font(T.Fonts.lede)
                        .foregroundStyle(T.Colors.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PageHeading where Trailing == EmptyView {
    init(title: String, lede: String? = nil) {
        self.init(title: title, lede: lede, trailing: { EmptyView() })
    }
}

// MARK: - Card

/// Section card on a `surface` fill. No border: the card stands out by tone alone.
struct SettingsCard<Content: View, Accessory: View>: View {
    let title: String?
    let accessory: Accessory
    let content: Content

    init(title: String? = nil, @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.title = title
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: T.Metrics.groupTitleGap) {
            if let title {
                HStack(alignment: .firstTextBaseline, spacing: T.Metrics.grid) {
                    Text(title)
                        .font(T.Fonts.groupTitle)
                        .foregroundStyle(T.Colors.text)
                    Spacer(minLength: 0)
                    accessory
                }
                .padding(.horizontal, T.Metrics.grid / 2)
            }
            // spacing 0: RowDivider provides the spacing between rows.
            VStack(spacing: 0) {
                content
            }
            .padding(.vertical, T.Metrics.grid / 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(rounded(T.Metrics.radiusCard).fill(T.Colors.surface))
        }
    }
}

extension SettingsCard where Accessory == EmptyView {
    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

// MARK: - Row

/// Card row: [leading] title (i) … control. Explanations go in the `info` tooltip; `subtitle` is
/// for data summaries only, `problem` shows in red.
struct SettingRow<Leading: View, Control: View>: View {
    let title: String
    let info: String?
    let subtitle: String?
    let problem: String?
    let leading: Leading
    let control: Control

    init(
        title: String,
        info: String? = nil,
        subtitle: String? = nil,
        problem: String? = nil,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder control: () -> Control
    ) {
        self.title = title
        self.info = info
        self.subtitle = subtitle
        self.problem = problem
        self.leading = leading()
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: T.Metrics.rowGap) {
            leading
            VStack(alignment: .leading, spacing: T.Metrics.grid / 4) {
                HStack(spacing: T.Metrics.grid / 2) {
                    Text(title)
                        .font(T.Fonts.row)
                        .foregroundStyle(T.Colors.text)
                    if let info {
                        InfoMark(text: info)
                    }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(T.Fonts.rowSubtitle)
                        .foregroundStyle(T.Colors.secondary)
                }
                if let problem {
                    Text(problem)
                        .font(T.Fonts.rowSubtitle)
                        .foregroundStyle(T.Colors.danger)
                }
            }
            Spacer(minLength: T.Metrics.grid)
            // The control keeps its natural width so button text never wraps; the title wraps instead.
            control
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, T.Metrics.rowPaddingH)
        .padding(.vertical, T.Metrics.grid)
        .frame(minHeight: T.Metrics.rowMinHeight)
    }
}

extension SettingRow where Leading == EmptyView {
    init(
        title: String,
        info: String? = nil,
        subtitle: String? = nil,
        problem: String? = nil,
        @ViewBuilder control: () -> Control
    ) {
        self.init(title: title, info: info, subtitle: subtitle, problem: problem,
                  leading: { EmptyView() }, control: control)
    }
}

/// Small (i) next to the title: a tooltip instead of a description line.
private struct InfoMark: View {
    let text: String

    var body: some View {
        Image(systemName: "info.circle")
            .font(.system(size: T.Metrics.infoIconSize, weight: .medium))
            .foregroundStyle(T.Colors.tertiary)
            .help(text)
            .accessibilityLabel(text)
    }
}

struct RowDivider: View {
    var body: some View {
        Rectangle()
            .fill(T.Colors.hairline)
            .frame(height: T.Metrics.hairlineWidth)
            .padding(.leading, T.Metrics.rowPaddingH)
    }
}

// MARK: - Buttons

/// Shared style with a pressed state; `.plain` shows neither pressed nor hover. Hover comes from the view.
private struct TonalButtonStyle: ButtonStyle {
    let radius: CGFloat
    let baseFill: Color?
    let isHovering: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                ZStack {
                    if let baseFill {
                        rounded(radius).fill(baseFill)
                    }
                    // Hover 4%, pressed 8% of the text color: shifts the same way in both themes.
                    rounded(radius).fill(T.Colors.text.opacity(
                        configuration.isPressed ? T.Opacity.hover * 2 : (isHovering ? T.Opacity.hover : 0)
                    ))
                }
            )
            .contentShape(rounded(radius))
    }
}

/// Text button: `standard` = inset fill, `quiet` = unfilled secondary text. No accent fill
/// (accent is reserved for state and selection).
struct TextButton: View {
    enum Style { case standard, quiet }

    let title: String
    let style: Style
    let isEnabled: Bool
    let help: String?
    let action: () -> Void

    @State private var isHovering = false

    init(_ title: String, style: Style = .standard, isEnabled: Bool = true, help: String? = nil,
         action: @escaping () -> Void) {
        self.title = title
        self.style = style
        self.isEnabled = isEnabled
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(T.Fonts.button)
                .lineLimit(1)
                .foregroundStyle(style == .standard ? T.Colors.text : T.Colors.secondary)
                .padding(.horizontal, T.Metrics.buttonPaddingH)
                .frame(height: T.Metrics.buttonHeight)
        }
        .buttonStyle(TonalButtonStyle(
            radius: T.Metrics.radiusChip,
            baseFill: style == .standard ? T.Colors.inset : nil,
            isHovering: isHovering && isEnabled
        ))
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : T.Opacity.disabled)
        .onHover { isHovering = $0 }   // instant, no animation
        .help(help ?? "")
    }
}

/// Square icon button for row actions (delete, rename, clear). Background only on hover;
/// `help` is both tooltip and accessibility label.
struct IconButton: View {
    let symbol: String
    let help: String
    let isEnabled: Bool
    let action: () -> Void

    @State private var isHovering = false

    init(_ symbol: String, help: String, isEnabled: Bool = true, action: @escaping () -> Void) {
        self.symbol = symbol
        self.help = help
        self.isEnabled = isEnabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: T.Metrics.iconButtonGlyph, weight: .medium))
                .foregroundStyle(T.Colors.secondary)
                .frame(width: T.Metrics.iconButtonSize, height: T.Metrics.iconButtonSize)
        }
        .buttonStyle(TonalButtonStyle(
            radius: T.Metrics.radiusChip,
            baseFill: isHovering && isEnabled ? T.Colors.inset : nil,
            isHovering: false
        ))
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : T.Opacity.disabled)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Segmented control

/// macOS-style segmented control: inset background, selected segment with surface fill and soft
/// shadow. `nil` selection highlights nothing.
struct SegmentedChips: View {
    let options: [String]
    @Binding var selection: Int?

    @State private var hovered: Int?

    init(options: [String], selection: Binding<Int?>) {
        self.options = options
        self._selection = selection
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, label in
                segment(index: index, label: label)
            }
        }
        .padding(T.Metrics.segmentInset)
        .background(rounded(T.Metrics.radiusRow).fill(T.Colors.inset))
        .animation(.easeOut(duration: T.Motion.duration), value: selection)
    }

    private var segmentRadius: CGFloat {
        T.Metrics.radius(outer: T.Metrics.radiusRow, inset: T.Metrics.segmentInset)
    }

    private func segment(index: Int, label: String) -> some View {
        let isSelected = selection == index
        return Button {
            selection = index
        } label: {
            Text(label)
                .font(T.Fonts.segment)
                .foregroundStyle(isSelected ? T.Colors.text : T.Colors.secondary)
                .lineLimit(1)
                .padding(.horizontal, T.Metrics.segmentPaddingH)
                .frame(minHeight: T.Metrics.buttonHeight - 2 * T.Metrics.segmentInset)
                .background(
                    ZStack {
                        if isSelected {
                            rounded(segmentRadius)
                                .fill(T.Colors.surface)
                                // No y offset: a downward shadow filled the 2pt gap and made the
                                // segment look stuck to the bottom edge.
                                .shadow(color: T.Colors.softShadow, radius: 1, y: 0)
                        } else if hovered == index {
                            rounded(segmentRadius).fill(T.Colors.text.opacity(T.Opacity.hover))
                        }
                    }
                )
                .contentShape(rounded(segmentRadius))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? index : (hovered == index ? nil : hovered) }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Keycap chips

/// Turns text like "ctrl+alt+left" into ⌃ ⌥ ← chips; unparseable text shows one "Not set" chip.
struct KeycapChips: View {
    let text: String

    init(text: String) {
        self.text = text
    }

    var body: some View {
        HStack(spacing: T.Metrics.chipSpacing) {
            if let combo = KeyCombo(parsing: text) {
                // `description` is in canonical order (ctrl, alt, cmd, shift, key).
                ForEach(Array(combo.description.split(separator: "+").enumerated()), id: \.offset) { _, part in
                    Keycap(label: Self.glyph(for: String(part)), isSet: true)
                }
            } else {
                Keycap(label: "Not set", isSet: false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(KeyCombo(parsing: text)?.description ?? "Not set")
    }

    /// Canonical key/modifier name → keyboard symbol; unknown names are uppercased.
    static func glyph(for name: String) -> String {
        switch name {
        case "ctrl": return "⌃"
        case "alt": return "⌥"
        case "cmd": return "⌘"
        case "shift": return "⇧"
        case "left": return "←"
        case "right": return "→"
        case "up": return "↑"
        case "down": return "↓"
        case "return": return "↩"
        case "escape": return "⎋"
        case "backspace": return "⌫"
        case "forwarddelete": return "⌦"
        case "space": return "␣"
        case "tab": return "⇥"
        case "home": return "↖"
        case "end": return "↘"
        case "pageup": return "⇞"
        case "pagedown": return "⇟"
        default: return name.uppercased()
        }
    }
}

/// One key. "Not set" is a flat inset (a gap, not a key); assigned keys look physical.
private struct Keycap: View {
    let label: String
    let isSet: Bool

    var body: some View {
        let shape = rounded(T.Metrics.radiusChip)
        Text(label)
            .font(T.Fonts.keycap)
            .foregroundStyle(isSet ? T.Colors.text : T.Colors.secondary)
            .padding(.horizontal, T.Metrics.grid / 2 + (isSet ? 0 : T.Metrics.grid / 2))
            .frame(minWidth: T.Metrics.chipHeight, minHeight: T.Metrics.chipHeight)
            .background {
                if isSet {
                    shape
                        .fill(LinearGradient(colors: [T.Colors.keycapTop, T.Colors.keycapBottom],
                                             startPoint: .top, endPoint: .bottom))
                        // 1pt bottom shadow, no blur: the key's height.
                        .shadow(color: T.Colors.keycapShadow, radius: 0, y: T.Metrics.hairlineWidth)
                        .overlay(
                        // Top-edge highlight fading toward the middle: light from above.
                            shape.strokeBorder(
                                LinearGradient(colors: [T.Colors.keycapHighlight, .clear],
                                               startPoint: .top, endPoint: .center),
                                lineWidth: T.Metrics.hairlineWidth
                            )
                        )
                } else {
                    shape.fill(T.Colors.inset)
                }
            }
    }
}

// MARK: - Sheet (cardless rows for the Shortcuts page)

/// Sheet section header with an optional small trailing action (e.g. quiet "Reset").
struct SheetSection: View {
    let title: String
    let accessory: AnyView

    init(_ title: String, @ViewBuilder accessory: () -> some View) {
        self.title = title
        self.accessory = AnyView(accessory())
    }

    init(_ title: String) {
        self.init(title, accessory: { EmptyView() })
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: T.Metrics.grid) {
            Text(title)
                .font(T.Fonts.caption)
                .foregroundStyle(T.Colors.secondary)
            Spacer(minLength: 0)
            accessory
        }
        .padding(.horizontal, T.Metrics.sheetRowPaddingH)
        .padding(.top, T.Metrics.sheetSectionTop)
        .padding(.bottom, T.Metrics.sheetSectionBottom)
        .overlay(alignment: .bottom) { Hairline() }
    }
}

/// Sheet row: key (fixed column) | middle (flexible) | trailing (keycaps, value), with a hairline
/// below and no box. Background (hover, recording) is the caller's job.
struct SheetRow<Middle: View, Trailing: View>: View {
    let key: String
    let keySubtitle: String?
    let middle: Middle
    let trailing: Trailing

    init(key: String, keySubtitle: String? = nil, @ViewBuilder middle: () -> Middle, @ViewBuilder trailing: () -> Trailing) {
        self.key = key
        self.keySubtitle = keySubtitle
        self.middle = middle()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: T.Metrics.rowGap) {
            VStack(alignment: .leading, spacing: T.Metrics.grid / 4) {
                Text(key)
                    .font(T.Fonts.sheetKey)
                    .foregroundStyle(T.Colors.secondary)
                    .lineLimit(1)
                if let keySubtitle {
                    Text(keySubtitle)
                        .font(T.Fonts.rowSubtitle)
                        .foregroundStyle(T.Colors.tertiary)
                        .lineLimit(1)
                }
            }
            .frame(width: T.Metrics.sheetKeyColumn, alignment: .leading)
            // The empty ZStack layer makes the middle column take full width even when empty;
            // otherwise the row shrinks, the hairline is short and keycaps don't align right.
            ZStack(alignment: .leading) {
                Color.clear.frame(height: 0)
                middle
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, T.Metrics.sheetRowPaddingH)
        .frame(minHeight: T.Metrics.sheetRowMinHeight)
        .overlay(alignment: .bottom) { Hairline() }
    }
}

extension SheetRow where Middle == EmptyView {
    init(key: String, keySubtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.init(key: key, keySubtitle: keySubtitle, middle: { EmptyView() }, trailing: trailing)
    }
}

private struct Hairline: View {
    var body: some View {
        Rectangle()
            .fill(T.Colors.hairline)
            .frame(height: T.Metrics.hairlineWidth)
    }
}

// MARK: - Shortcut row

/// A shortcut: sheet row, click anywhere to record via `HotkeyRecorderModel` (local monitor only).
/// While recording the row is accent-tinted; on hover, Clear (and delete if present) appear.
struct ShortcutRow: View {
    let name: String
    /// Second line under the name (e.g. raw id of a saved selection); nil for one line.
    let subtitle: String?
    @Binding var keys: String
    let problem: String?
    let showsClear: Bool
    let onDelete: (() -> Void)?

    @StateObject private var recorder = HotkeyRecorderModel()
    @State private var isHovering = false

    init(name: String, subtitle: String? = nil, keys: Binding<String>, problem: String? = nil, showsClear: Bool = true,
         onDelete: (() -> Void)? = nil) {
        self.name = name
        self.subtitle = subtitle
        self._keys = keys
        self.problem = problem
        self.showsClear = showsClear
        self.onDelete = onDelete
    }

    var body: some View {
        SheetRow(key: name, keySubtitle: subtitle) {
            middle
        } trailing: {
            HStack(spacing: T.Metrics.grid) {
                // Buttons appear on hover only, but their space is always reserved so the row doesn't jump.
                if showsClear {
                    IconButton("xmark", help: "Clear") { keys = "" }
                        .opacity(showsClearButton ? 1 : 0)
                        .allowsHitTesting(showsClearButton)
                        .accessibilityHidden(!showsClearButton)
                }
                if let onDelete {
                    IconButton("minus.circle", help: "Delete", action: onDelete)
                        .opacity(showsActions ? 1 : 0)
                        .allowsHitTesting(showsActions)
                }
                KeycapChips(text: keys)
                    .opacity(recorder.isRecording ? T.Opacity.disabled : 1)
            }
        }
        .background(rowBackground)
        // Empty areas are clickable too; inner IconButtons get their clicks first.
        .contentShape(Rectangle())
        .onTapGesture { toggleRecording() }
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: T.Motion.duration), value: recorder.isRecording)
        .onDisappear { recorder.stop() }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(name)
        .accessibilityHint(recorder.isRecording ? "Press keys, or Escape to cancel" : "Record shortcut")
        .accessibilityAction { toggleRecording() }
    }

    private var showsActions: Bool { isHovering && !recorder.isRecording }
    private var showsClearButton: Bool { showsActions && !keys.isEmpty }

    @ViewBuilder private var middle: some View {
        if recorder.isRecording {
            if let recordingProblem = recorder.problem {
                // Recording continues on an unsafe/unsupported key; the reason shows here.
                Text(recordingProblem)
                    .font(T.Fonts.rowSubtitle)
                    .foregroundStyle(T.Colors.danger)
            } else {
                (Text("Press keys… ") + Text("esc").foregroundColor(T.Colors.accent) + Text(" to cancel"))
                    .font(T.Fonts.row)
                    .foregroundStyle(T.Colors.secondary)
            }
        } else if let problem {
            Text(problem)
                .font(T.Fonts.rowSubtitle)
                .foregroundStyle(T.Colors.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var rowBackground: some View {
        if recorder.isRecording {
            Rectangle().fill(T.Colors.accentTint)
        } else if isHovering {
            Rectangle().fill(T.Colors.text.opacity(T.Opacity.hover))
        }
    }

    private func toggleRecording() {
        if recorder.isRecording {
            recorder.stop()
        } else {
            // Stop any other row first (DidEnd), then start (DidStart), so AppDelegate's
            // suspend/resume order stays consistent and only one monitor runs.
            let active = ActiveRecorder.shared
            if let previous = active.current, previous !== recorder {
                previous.stop()
            }
            active.current = recorder
            recorder.start { combo in keys = combo.description }
        }
    }
}

/// Ensures only one `ShortcutRow` records at a time. Holds the model weakly.
@MainActor
final class ActiveRecorder {
    static let shared = ActiveRecorder()
    weak var current: HotkeyRecorderModel?
    private init() {}
}

// MARK: - Sidebar rows

/// Geometry shared by the brand row and the page rows: same padding, icon column, icon–text gap
/// and height, so the app icon and the page icons always line up.
private struct SidebarRowLayout<Icon: View>: View {
    let title: String
    let font: Font
    let icon: Icon

    init(title: String, font: Font, @ViewBuilder icon: () -> Icon) {
        self.title = title
        self.font = font
        self.icon = icon()
    }

    var body: some View {
        HStack(spacing: T.Metrics.grid) {
            icon
                .frame(width: T.Metrics.sidebarIconSize)
            Text(title)
                .font(font)
                .foregroundStyle(T.Colors.text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, T.Metrics.grid)
        .frame(maxWidth: .infinity, minHeight: T.Metrics.sidebarRowHeight, maxHeight: T.Metrics.sidebarRowHeight)
    }
}

struct SidebarBrandRow: View {
    var body: some View {
        // Larger than a nav row, but the icon's left edge stays in the nav icon column.
        HStack(spacing: T.Metrics.grid) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: T.Metrics.sidebarBrandIconSize, height: T.Metrics.sidebarBrandIconSize)
                .accessibilityHidden(true)
                .padding(.leading, T.Metrics.sidebarBrandIconInset)
            Text("Parcel")
                .font(T.Fonts.sidebarTitle)
                .foregroundStyle(T.Colors.text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, T.Metrics.grid)
        .frame(maxWidth: .infinity, minHeight: T.Metrics.sidebarBrandRowHeight,
               maxHeight: T.Metrics.sidebarBrandRowHeight)
    }
}

/// Full-width page button; accent tint and icon when selected, 4% on hover.
struct SidebarRow: View {
    let symbol: String
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    init(symbol: String, title: String, isSelected: Bool, action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.isSelected = isSelected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            SidebarRowLayout(title: title, font: T.Fonts.sidebar) {
                Image(systemName: symbol)
                    .font(.system(size: T.Metrics.sidebarIconSize - T.Metrics.grid / 2, weight: .medium))
                    .foregroundStyle(isSelected ? T.Colors.accent : T.Colors.secondary)
            }
            .background(rounded(T.Metrics.radiusRow).fill(background))
            .contentShape(rounded(T.Metrics.radiusRow))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var background: Color {
        if isSelected { return T.Colors.accentTint }
        return isHovering ? T.Colors.text.opacity(T.Opacity.hover) : .clear
    }
}

// MARK: - Empty state

struct EmptyState: View {
    let symbol: String
    let message: String
    let actionTitle: String?
    let action: (() -> Void)?

    init(symbol: String, message: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.symbol = symbol
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        VStack(spacing: T.Metrics.grid) {
            Image(systemName: symbol)
                .font(.system(size: T.Metrics.emptyIconSize))
                .foregroundStyle(T.Colors.tertiary)
            Text(message)
                .font(T.Fonts.row)
                .foregroundStyle(T.Colors.secondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                TextButton(actionTitle, action: action)
                    .padding(.top, T.Metrics.grid / 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, T.Metrics.pagePadding)
        .padding(.horizontal, T.Metrics.rowPaddingH)
    }
}

// MARK: - Inline editor

/// Editor opened below a row (text field etc.) + "Done", aligned with the row text.
struct InlineEditor<Content: View>: View {
    let content: Content
    let onDone: () -> Void

    init(@ViewBuilder content: () -> Content, onDone: @escaping () -> Void) {
        self.content = content()
        self.onDone = onDone
    }

    var body: some View {
        HStack(spacing: T.Metrics.grid) {
            content
            TextButton("Done", action: onDone)
        }
        .padding(.horizontal, T.Metrics.rowPaddingH)
        .padding(.bottom, T.Metrics.grid)
    }
}

// MARK: - Switch

/// Unlabeled system switch in accent color (a legitimate accent use: state).
struct SwitchToggle: View {
    @Binding var isOn: Bool

    init(isOn: Binding<Bool>) {
        self._isOn = isOn
    }

    var body: some View {
        Toggle("", isOn: $isOn)
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(T.Colors.accent)
    }
}

// MARK: - Stage box

/// Dark gradient "stage" for look-once surfaces like the HUD preview and About header.
/// Dark in both themes (the HUD's own world).
/// `compact` is the small stage nested inside a card: even padding and the smaller row radius.
struct StageBox<Content: View>: View {
    let caption: String?
    let compact: Bool
    let content: Content

    init(caption: String? = nil, compact: Bool = false, @ViewBuilder content: () -> Content) {
        self.caption = caption
        self.compact = compact
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: T.Metrics.grid * 2) {
            content
                .frame(maxWidth: .infinity)
            if let caption {
                Text(caption)
                    .font(T.Fonts.hudSubtitle)
                    .foregroundStyle(T.Colors.stageCaption)
            }
        }
        .padding(.vertical, compact ? T.Metrics.stagePaddingCompact : T.Metrics.stagePaddingV)
        .padding(.horizontal, compact ? T.Metrics.stagePaddingCompact : T.Metrics.stagePaddingH)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            rounded(compact ? T.Metrics.radiusRow : T.Metrics.radiusCard)
                .fill(LinearGradient(colors: [T.Colors.stageTop, T.Colors.stageBottom],
                                     startPoint: .top, endPoint: .bottom))
        )
        .environment(\.colorScheme, .dark)
    }
}
