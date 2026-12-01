import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Settings window: sidebar + page. No Save button; controls bind to the model, which writes and
// applies changes with a short debounce. Validation shows inline; save/import errors at the page
// bottom, unreadable files at the top of their page.

private typealias T = SettingsTheme

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model)
                .frame(width: T.Metrics.sidebarWidth)
            Rectangle()
                .fill(T.Colors.hairline)
                .frame(width: T.Metrics.hairlineWidth)
            ScrollView {
                VStack(alignment: .leading, spacing: T.Metrics.grid * 3) {
                    page
                    footerProblems
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, T.Metrics.pagePadding)
                // Top inset matches the sidebar's, so the page title lines up with the brand row.
                .padding(.top, T.Metrics.pageTopPadding)
                .padding(.bottom, T.Metrics.pagePadding)
            }
        }
        .background(T.Colors.canvas)
        .frame(minWidth: T.Metrics.windowMinWidth, minHeight: T.Metrics.windowMinHeight)
        // The title bar is transparent; without this SwiftUI reserves its height on top of
        // pageTopPadding and the first rows sit ~40pt too low.
        .ignoresSafeArea(.container, edges: .top)
    }

    @ViewBuilder private var page: some View {
        switch model.selectedPage {
        case .general:   GeneralPage(model: model)
        case .shortcuts: ShortcutsPage(model: model)
        case .layouts:   LayoutsPage(model: model)
        case .about:     AboutPage(model: model)
        }
    }

    /// Problems not tied to a row (write failed, login item, import/export), shown at the bottom.
    @ViewBuilder private var footerProblems: some View {
        let prefixes = ["Could not save", "Launch at login", "Import failed", "Export failed"]
        let global = model.problems.filter { problem in prefixes.contains { problem.hasPrefix($0) } }
        if !global.isEmpty {
            VStack(alignment: .leading, spacing: T.Metrics.grid / 2) {
                ForEach(global, id: \.self) { problem in
                    Text(problem)
                        .font(T.Fonts.rowSubtitle)
                        .foregroundStyle(T.Colors.danger)
                }
            }
        }
    }
}

/// Warning for an unreadable file under the page title; messages start with the file name.
private struct LoadProblems: View {
    @ObservedObject var model: SettingsModel
    let fileName: String

    var body: some View {
        let lines = model.loadProblems.filter { $0.contains(fileName) }
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: T.Metrics.grid / 2) {
                ForEach(lines, id: \.self) { line in
                    Label(line, systemImage: "exclamationmark.triangle")
                        .font(T.Fonts.rowSubtitle)
                        .foregroundStyle(T.Colors.danger)
                }
            }
        }
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: T.Metrics.grid) {
            SidebarBrandRow()
            VStack(alignment: .leading, spacing: T.Metrics.grid / 2) {
                ForEach(SettingsPage.allCases) { page in
                    SidebarRow(symbol: Self.symbol(for: page), title: Self.title(for: page),
                               isSelected: model.selectedPage == page) {
                        model.selectedPage = page
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, T.Metrics.grid)
        // Leaves room for the traffic lights (fullSizeContentView).
        .padding(.top, T.Metrics.pageTopPadding)
        .padding(.bottom, T.Metrics.grid * 2)
        .background(T.Colors.canvas)
    }

    private static func symbol(for page: SettingsPage) -> String {
        switch page {
        case .general:   return "slider.horizontal.3"
        case .shortcuts: return "keyboard"
        case .layouts:   return "rectangle.3.group"
        case .about:     return "info.circle"
        }
    }

    private static func title(for page: SettingsPage) -> String {
        switch page {
        case .general:   return "General"
        case .shortcuts: return "Shortcuts"
        case .layouts:   return "Layouts"
        case .about:     return "About"
        }
    }
}

// MARK: - General

private struct GeneralPage: View {
    @ObservedObject var model: SettingsModel
    /// Keeps the steppers open after "Custom…" even if the size matches a preset.
    @State private var customChosen = false
    @State private var confirmingReset = false
    /// Primary display name and visibleFrame ratio for the preview. Not read in body (every stepper
    /// click re-evaluates it); refreshed on appear and on screen parameter changes.
    @State private var displayName = "Display"
    @State private var displayAspect: CGFloat = 16.0 / 10.0

    private static let presets: [(cols: Int, rows: Int)] = [(4, 3), (6, 4), (8, 6), (12, 8)]
    private static let presetLabels = presets.map { "\($0.cols)×\($0.rows)" } + ["Custom…"]
    private static let customIndex = presets.count
    private static let gridRange = 1...24

    var body: some View {
        let cols = model.settings.gridCols, rows = model.settings.gridRows

        VStack(alignment: .leading, spacing: T.Metrics.titleGap) {
            VStack(alignment: .leading, spacing: T.Metrics.grid) {
                PageHeading(title: "General")
                LoadProblems(model: model, fileName: "settings.json")
            }

            VStack(alignment: .leading, spacing: T.Metrics.groupGap) {
                gridCard(cols: cols, rows: rows)

                SettingsCard {
                    SettingRow(title: "Auto-restore layouts",
                               info: "Restore the saved layout when displays connect or disconnect.") {
                        SwitchToggle(isOn: $model.settings.autoRestoreLayouts)
                    }
                    RowDivider()
                    SettingRow(title: "Launch at login") {
                        SwitchToggle(isOn: $model.launchAtLogin)
                    }
                    RowDivider()
                    SettingRow(title: "Welcome window") {
                        TextButton("Show Again") { model.showWelcome() }
                    }
                }

                HStack(spacing: T.Metrics.rowGap) {
                    TextButton("Reset to Defaults") { confirmingReset = true }
                        .confirmationDialog("Reset settings and shortcuts to their defaults?",
                                            isPresented: $confirmingReset) {
                            Button("Reset", role: .destructive) { model.resetToDefaults() }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Saved layouts and Launch at login are kept.")
                        }
                    caption("Saved layouts and Launch at login are kept.")
                }
            }
        }
        .onAppear { refreshPrimaryDisplay() }
        // Subscribed only while the page is visible.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            refreshPrimaryDisplay()
        }
    }

    private func refreshPrimaryDisplay() {
        let primary = DisplayService.activeDisplays().first { $0.isPrimary }
        displayName = primary?.name ?? "Display"
        let visible = primary?.visibleFrame ?? .zero
        displayAspect = visible.height > 0 ? visible.width / visible.height : 16.0 / 10.0
    }

    private func gridCard(cols: Int, rows: Int) -> some View {
        SettingsCard {
            SettingRow(title: "Grid size", problem: gridProblem) {
                SegmentedChips(options: Self.presetLabels, selection: presetSelection)
            }
            if selectedIndex == Self.customIndex {
                RowDivider()
                SettingRow(title: "Custom size") {
                    HStack(spacing: T.Metrics.grid * 3) {
                        stepper("Cols", value: $model.settings.gridCols)
                        stepper("Rows", value: $model.settings.gridRows)
                    }
                }
            }
            RowDivider()
            // Holding ⌘/⌥ in the HUD increases grid density.
            SettingRow(title: "While the grid is open") {
                caption("⌘ adds 2 · ⌥ adds 3")
            }
            RowDivider()
            previewRow(cols: cols, rows: rows)
        }
    }

    private func previewRow(cols: Int, rows: Int) -> some View {
        HStack(alignment: .top, spacing: T.Metrics.rowGap) {
            VStack(alignment: .leading, spacing: T.Metrics.grid / 4) {
                Text("Preview")
                    .font(T.Fonts.row)
                    .foregroundStyle(T.Colors.text)
                caption("\(cols) × \(rows) on \(displayName)")
            }
            Spacer(minLength: T.Metrics.grid)
            StageBox(compact: true) {
                // The preview is laid out at HUD size and drawn smaller, so its type and
                // spacing keep the real proportions.
                Miniature(scale: T.Metrics.hudPreviewScale) {
                    HUDPreview(cols: cols, rows: rows, selection: Self.sampleSelection(cols: cols, rows: rows),
                               title: "Parcel — Xcode",
                               displayName: displayName, aspect: displayAspect)
                        .frame(width: T.Metrics.hudPreviewWidth)
                        .scaleEffect(T.Metrics.hudPreviewScale, anchor: .topLeading)
                }
            }
            .frame(width: T.Metrics.hudPreviewWidth * T.Metrics.hudPreviewScale + 2 * T.Metrics.stagePaddingCompact)
        }
        .padding(.horizontal, T.Metrics.rowPaddingH)
        .padding(.vertical, T.Metrics.heroPadding)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(T.Fonts.caption)
            .foregroundStyle(T.Colors.secondary)
    }

    /// Preset matching the current size, else Custom… (also when the user chose Custom…).
    private var selectedIndex: Int {
        if customChosen { return Self.customIndex }
        let cols = model.settings.gridCols, rows = model.settings.gridRows
        return Self.presets.firstIndex { $0.cols == cols && $0.rows == rows } ?? Self.customIndex
    }

    private var presetSelection: Binding<Int?> {
        Binding(
            get: { selectedIndex },
            set: { newValue in
                guard let index = newValue else { return }
                if index < Self.presets.count {
                    customChosen = false
                    model.settings.gridCols = Self.presets[index].cols
                    model.settings.gridRows = Self.presets[index].rows
                } else {
                    customChosen = true
                }
            }
        )
    }

    private func stepper(_ label: String, value: Binding<Int>) -> some View {
        HStack(spacing: T.Metrics.grid) {
            Text(label)
                .font(T.Fonts.row)
                .foregroundStyle(T.Colors.secondary)
            Text("\(value.wrappedValue)")
                .font(T.Fonts.keycap)
                .foregroundStyle(T.Colors.text)
                .frame(minWidth: T.Metrics.chipHeight)
            Stepper(label, value: value, in: Self.gridRange)
                .labelsHidden()
        }
    }

    /// Reports out-of-range values from the file (the stepper itself is limited to 1…24).
    private var gridProblem: String? {
        let cols = model.settings.gridCols, rows = model.settings.gridRows
        guard !Self.gridRange.contains(cols) || !Self.gridRange.contains(rows) else { return nil }
        return "Grid size must be between 1 and 24 (currently \(cols)×\(rows))"
    }

    /// Sample selection: top two rows, rightmost three columns, clamped on small grids.
    private static func sampleSelection(cols: Int, rows: Int) -> GridSelection {
        let lastCol = max(cols - 1, 0), lastRow = max(rows - 1, 0)
        return GridSelection(rows: 0...min(1, lastRow), cols: max(cols - 3, 0)...lastCol)
    }
}

// MARK: - Shortcuts

private struct ShortcutsPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeading(title: "Shortcuts", lede: "Click a shortcut to record a new one. Esc cancels.") {
                TextButton("Add from Last Grid Selection",
                           isEnabled: model.lastGridSelection != nil,
                           help: "Make a selection in the grid HUD first") {
                    model.addFromLastGridSelection()
                }
            }
            LoadProblems(model: model, fileName: "shortcuts.json")
                .padding(.top, T.Metrics.grid)

            ForEach(ShortcutGroup.allCases) { group in
                section(for: group)
            }
        }
    }

    @ViewBuilder private func section(for group: ShortcutGroup) -> some View {
        switch group {
        case .grid:
            SheetSection(group.title)
            ShortcutRow(name: "Show Grid", keys: $model.settings.hudHotkey,
                        problem: model.hudHotkeyProblem, showsClear: false)
        case .savedSelections:
            SheetSection(group.title)
            if model.savedSelections.isEmpty {
                EmptyState(symbol: "square.grid.3x3",
                           message: "No saved selections yet. Select an area in the grid HUD, then add it here.")
            } else {
                ForEach(model.savedSelections, id: \.action) { binding in
                    ShortcutRow(name: ActionPresentation.name(for: binding.action),
                                subtitle: binding.action,
                                keys: keys(for: binding.action),
                                problem: model.problem(for: binding.action),
                                onDelete: { model.removeBinding(action: binding.action) })
                }
            }
        default:
            SheetSection(group.title) {
                TextButton("Reset", style: .quiet) { model.resetToDefaults(group) }
            }
            ForEach(group.presets, id: \.self) { preset in
                ShortcutRow(name: ActionPresentation.name(for: preset.id),
                            keys: keys(for: preset.id),
                            problem: model.problem(for: preset.id))
            }
        }
    }

    /// Binding for the recorder; writes go through `setKeys` (empty keys delete a preset row,
    /// saved selections keep an empty row).
    private func keys(for actionID: String) -> Binding<String> {
        Binding(
            get: { model.keys(for: actionID) },
            set: { model.setKeys($0, for: actionID) }
        )
    }
}

// MARK: - Layouts

private struct LayoutsPage: View {
    @ObservedObject var model: SettingsModel
    /// Index of the layout whose rename field is open.
    @State private var renamingIndex: Int?
    @State private var draftName = ""

    var body: some View {
        // Read once per body evaluation (each keystroke in the name field re-evaluates body).
        let active = DisplayService.activeDisplays()
        let currentKey = DisplayConfigurationKey(displays: active)
        VStack(alignment: .leading, spacing: T.Metrics.grid * 3) {
            VStack(alignment: .leading, spacing: T.Metrics.grid) {
                PageHeading(title: "Layouts") {
                    if !model.layouts.isEmpty {
                        TextButton("Save Current Layout") { model.saveCurrentLayout() }
                    }
                }
                LoadProblems(model: model, fileName: "layouts.json")
            }

            SettingsCard {
                if model.layouts.isEmpty {
                    EmptyState(symbol: "rectangle.3.group", message: "No layouts yet.",
                               actionTitle: "Save Current Layout") { model.saveCurrentLayout() }
                } else {
                    // Layouts have no id, so indices are used. ForEach may render once more with a
                    // stale index during deletion; every access checks the index.
                    ForEach(model.layouts.indices, id: \.self) { index in
                        if model.layouts.indices.contains(index) {
                            if index > 0 { RowDivider() }
                            row(model.layouts[index], index: index, active: active, currentKey: currentKey)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func row(_ layout: Layout, index: Int,
                                  active: [Display], currentKey: DisplayConfigurationKey) -> some View {
        let displays = layout.configuration.ids.count
        let names = model.displayNames(for: layout, activeDisplays: active).joined(separator: " · ")
        let windows = layout.windows.count
        let restorable = model.canRestore(layout, currentKey: currentKey)
        let saved = layout.savedAt.formatted(date: .abbreviated, time: .shortened)
        SettingRow(
            title: SettingsModel.title(for: layout),
            subtitle: "\(displays) display\(displays == 1 ? "" : "s") · \(names)\n"
                + "\(windows) window\(windows == 1 ? "" : "s") · saved \(saved)",
            leading: { LayoutThumbnail(layout: layout, activeDisplays: active) }
        ) {
            HStack(spacing: T.Metrics.grid / 2) {
                IconButton("arrow.counterclockwise",
                           help: restorable ? "Restore" : "Connect the same displays to restore this layout",
                           isEnabled: restorable) {
                    model.restoreLayout(layout)
                }
                IconButton("pencil", help: "Rename") {
                    if renamingIndex == index {
                        renamingIndex = nil
                    } else {
                        draftName = layout.name ?? ""
                        renamingIndex = index
                    }
                }
                IconButton("trash", help: "Delete") {
                    renamingIndex = nil
                    model.deleteLayout(at: IndexSet(integer: index))
                }
            }
        }
        if renamingIndex == index {
            InlineEditor {
                TextField("Name", text: $draftName, prompt: Text("Layout name"))
                    .textFieldStyle(.roundedBorder)
                    .font(T.Fonts.row)
                    .onSubmit { commitRename(index) }
            } onDone: { commitRename(index) }
        }
    }

    private func commitRename(_ index: Int) {
        model.renameLayout(at: index, to: draftName)
        renamingIndex = nil
    }
}

// MARK: - About

private struct AboutPage: View {
    @ObservedObject var model: SettingsModel

    private static let repoURL = URL(string: "https://github.com/ismaildkc/parcel")!

    var body: some View {
        VStack(alignment: .leading, spacing: T.Metrics.grid * 3) {
            PageHeading(title: "About")

            // The dark stage appears only in this identity block.
            StageBox {
                VStack(spacing: T.Metrics.grid / 2) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .frame(width: T.Metrics.aboutIconSize, height: T.Metrics.aboutIconSize)
                        .padding(.bottom, T.Metrics.grid)
                    Text("Parcel")
                        .font(T.Fonts.aboutName)
                        .foregroundStyle(Color.white)
                    Text("\(Self.version) (\(Self.build))")
                        .font(T.Fonts.version)
                        .foregroundStyle(Color.white.opacity(0.55))
                    Text("Grid overlay window manager for macOS.")
                        .font(T.Fonts.row)
                        .foregroundStyle(Color.white.opacity(0.7))
                        .padding(.top, T.Metrics.grid / 2)
                }
                .frame(maxWidth: .infinity)
            }

            SettingsCard {
                SettingRow(title: "Accessibility",
                           subtitle: PermissionService.isTrusted ? "Granted" : "Not granted") {
                    TextButton("Open System Settings") { PermissionService.openSystemSettings() }
                }
                RowDivider()
                SettingRow(title: "Export Settings…", subtitle: "Save shortcuts, grid and layouts to a file.") {
                    TextButton("Export…") { exportSettings() }
                }
                RowDivider()
                SettingRow(title: "Import Settings…") {
                    TextButton("Import…") { importSettings() }
                }
                RowDivider()
                SettingRow(title: "GitHub", subtitle: "github.com/ismaildkc/parcel") {
                    TextButton("Open") { NSWorkspace.shared.open(Self.repoURL) }
                }
                // Advanced row shown while ⌥ is held, for editing the files by hand.
                if model.optionKeyHeld {
                    RowDivider()
                    SettingRow(title: "Config folder", subtitle: "Advanced. Files are rewritten by Parcel.") {
                        TextButton("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([model.configFolderURL])
                        }
                    }
                }
            }
        }
    }

    private static var exportType: UTType {
        UTType(filenameExtension: SettingsModel.exportFileExtension) ?? .json
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = SettingsModel.defaultExportFileName
        panel.allowedContentTypes = [Self.exportType]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.exportSettings(to: url)
        } catch {
            model.problems.append("Export failed: \(error.localizedDescription)")
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.exportType, .json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.importSettings(from: url)
        } catch {
            model.problems.append("Import failed: \(error.localizedDescription)")
        }
    }

    private static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    private static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }
}


// MARK: - Miniature

/// Reports its child's size multiplied by `scale`. `scaleEffect` alone only changes how a view
/// is drawn, not the space it takes, so the scaled preview would leave an empty margin.
private struct Miniature: SwiftUI.Layout {
    let scale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let size = child.sizeThatFits(.unspecified)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: .unspecified)
    }
}
