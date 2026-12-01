import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// `--render-hud <dir>`: draws the HUD to PNGs offscreen, with no Accessibility, hotkeys or
/// visible windows. Panels are built from synthetic displays and captured with `cacheDisplay`.
/// Vibrancy does not render offscreen, so `Theme.offscreenRendering` substitutes a flat fill;
/// blur is checked on a real screen.
enum HUDRenderer {
    struct RenderError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Output file prefixes; writing is refused if the directory holds anything else.
    private static let filePrefixes = ["hud-", "preview-", "scene-", "settings-"]

    /// Bitmap scale (Retina).
    private static let scale: CGFloat = 2
    private static let sceneScale: CGFloat = 1.0 / 3.0

    private struct Appearance {
        let label: String
        let appearance: NSAppearance
    }

    private struct SyntheticDisplay {
        let label: String
        let display: Display
    }

    // MARK: - Entry point

    @discardableResult
    static func run(outputDirectory: URL) throws -> [URL] {
        Theme.offscreenRendering = true
        try prepareDirectory(outputDirectory)

        guard let screen = NSScreen.screens.first ?? NSScreen.main else {
            throw RenderError(message: "No NSScreen available; AppKit needs a window server session.")
        }

        let appearances = [
            Appearance(label: "light", appearance: NSAppearance(named: .aqua)!),
            Appearance(label: "dark", appearance: NSAppearance(named: .darkAqua)!),
        ]
        let displays = syntheticDisplays(screen: screen)
        let icon = NSWorkspace.shared.icon(for: .applicationBundle)
        let title = "Parcel — README.md — Visual Studio Code"
        let selection = GridSelection(rows: 0...1, cols: 3...5)

        var written: [URL] = []
        func write(_ rep: NSBitmapImageRep, _ name: String) throws {
            let url = outputDirectory.appendingPathComponent(name)
            guard let data = rep.representation(using: .png, properties: [:]) else {
                throw RenderError(message: "PNG encoding failed for \(name)")
            }
            try data.write(to: url)
            written.append(url)
        }

        for appearance in appearances {
            for synthetic in displays {
                let panel = makePanel(
                    display: synthetic.display, density: .normal, icon: icon, title: title,
                    selection: selection, dimmed: false, appearance: appearance.appearance
                )
                let hud = try capture(panel.contentView!, appearance: appearance.appearance)
                try write(hud, "hud-\(appearance.label)-\(synthetic.label)-normal-selected.png")

                let model = GridModel(base: .default, density: .normal)
                let target = model.frame(for: selection, in: synthetic.display.visibleFrame)
                let scene = try renderScene(
                    display: synthetic.display, panelFrame: panel.frame, panelImage: hud,
                    targetFrame: target, appearance: appearance
                )
                try write(scene, "scene-\(appearance.label)-\(synthetic.label).png")
            }

            // Density variants on the built-in display, no selection.
            let builtin = displays[0]
            for (density, label) in [(GridDensity.command, "command"), (GridDensity.option, "option"),
                                     (GridDensity.commandOption, "command-option")] {
                let panel = makePanel(
                    display: builtin.display, density: density, icon: icon, title: title,
                    selection: nil, dimmed: false, appearance: appearance.appearance
                )
                let rep = try capture(panel.contentView!, appearance: appearance.appearance)
                try write(rep, "hud-\(appearance.label)-builtin-\(label).png")
            }

            let preview = try renderPreview(size: NSSize(width: 600, height: 360), appearance: appearance.appearance)
            try write(preview, "preview-\(appearance.label).png")
        }

        // Dimmed panel (drag in progress on another display), dark only.
        let dark = appearances[1]
        let dimmedPanel = makePanel(
            display: displays[0].display, density: .normal, icon: icon, title: title,
            selection: nil, dimmed: true, appearance: dark.appearance
        )
        try write(try capture(dimmedPanel.contentView!, appearance: dark.appearance), "hud-dark-builtin-dimmed.png")

        return written
    }

    // MARK: - Settings window (`--render-settings`)

    /// Fixed to match the real window's proportions.
    private static let settingsSize = NSSize(width: SettingsTheme.Metrics.windowMinWidth,
                                             height: SettingsTheme.Metrics.windowMinHeight)

    /// Renders every settings page in light and dark. `@MainActor` because `SettingsModel` is;
    /// main.swift calls it on the main thread before `app.run()`.
    @MainActor
    @discardableResult
    static func runSettings(outputDirectory: URL) throws -> [URL] {
        try prepareDirectory(outputDirectory)

        // Stores are redirected to a temp directory: SettingsModel writes defaults when files are
        // missing, and render mode must never touch real user data or leak it into PNGs.
        let sandbox = try makeSandboxStores()
        defer {
            SettingsStore.fileURLOverride = nil
            ShortcutStore.fileURLOverride = nil
            LayoutStore.fileURLOverride = nil
            try? FileManager.default.removeItem(at: sandbox)
        }

        let model = SettingsModel()
        // Sample data contains invalid rows on purpose so the issue list is visible.
        model.validate()

        let appearances = [
            Appearance(label: "light", appearance: NSAppearance(named: .aqua)!),
            Appearance(label: "dark", appearance: NSAppearance(named: .darkAqua)!),
        ]

        var written: [URL] = []
        for appearance in appearances {
            for page in SettingsPage.allCases {
                model.selectedPage = page
                let rep = try captureSettings(model: model, appearance: appearance.appearance)
                let url = outputDirectory.appendingPathComponent("settings-\(appearance.label)-\(page.rawValue).png")
                guard let data = rep.representation(using: .png, properties: [:]) else {
                    throw RenderError(message: "PNG encoding failed for \(url.lastPathComponent)")
                }
                try data.write(to: url)
                written.append(url)
            }
        }
        return written
    }

    /// Writes the three JSON files with fictional sample data to a temp directory and points the
    /// store overrides there. Returns the directory.
    private static func makeSandboxStores() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParcelRender-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        SettingsStore.fileURLOverride = dir.appendingPathComponent("settings.json")
        ShortcutStore.fileURLOverride = dir.appendingPathComponent("shortcuts.json")
        LayoutStore.fileURLOverride = dir.appendingPathComponent("layouts.json")

        try SettingsStore.save(AppSettings(gridCols: 8, gridRows: 6, autoRestoreLayouts: true, hudHotkey: "cmd+shift+d"))

        var bindings = ShortcutStore.defaults
        bindings.append(ShortcutBinding(keys: "ctrl+alt+1", action: "grid:6x4:r0-1:c3-5"))
        // Deliberate conflict (with Left Half) and an invalid key so row errors show in the PNG.
        // almostMaximize has no default binding, so the invalid row is not shadowed by a valid one.
        bindings.append(ShortcutBinding(keys: "ctrl+alt+left", action: "grid:4x3:r0-0:c0-1"))
        bindings.append(ShortcutBinding(keys: "xyz", action: "almostMaximize"))
        try ShortcutStore.save(bindings)

        let now = Date()
        var layouts = [
            Layout(
                configuration: DisplayConfigurationKey(ids: ["A1B2C3D4-0000-4000-8000-000000000001"]),
                savedAt: now,
                windows: samplePlacements(count: 7, display: "A1B2C3D4-0000-4000-8000-000000000001")
            ),
            Layout(
                configuration: DisplayConfigurationKey(ids: [
                    "A1B2C3D4-0000-4000-8000-000000000001",
                    "E5F60708-0000-4000-8000-000000000002",
                ]),
                savedAt: now.addingTimeInterval(-3 * 24 * 60 * 60),
                windows: samplePlacements(count: 12, display: "E5F60708-0000-4000-8000-000000000002")
            ),
        ]
        // A layout matching the connected display so "Restore" is enabled and the thumbnail is real.
        // The UUID only goes to the temp file; the PNG shows the display name.
        if let display = DisplayService.activeDisplays().first {
            let uuid = display.id.uuid
            layouts.insert(Layout(
                configuration: DisplayConfigurationKey(ids: [uuid]),
                savedAt: now.addingTimeInterval(-2 * 60 * 60),
                windows: [
                    WindowPlacement(bundleID: "com.microsoft.VSCode", title: "Editor", display: uuid,
                                    x: 0, y: 0, width: 0.625, height: 1),
                    WindowPlacement(bundleID: "com.apple.Safari", title: "Docs", display: uuid,
                                    x: 0.625, y: 0.5, width: 0.375, height: 0.5),
                    WindowPlacement(bundleID: "com.apple.Terminal", title: "Shell", display: uuid,
                                    x: 0.625, y: 0, width: 0.375, height: 0.5),
                ],
                name: "Focus"
            ), at: 0)
        }
        try LayoutStore.save(LayoutFile(layouts: layouts))
        return dir
    }

    /// Fictional placements; only the count matters (shown as "7 windows").
    private static func samplePlacements(count: Int, display: String) -> [WindowPlacement] {
        let apps = ["com.apple.Safari", "com.microsoft.VSCode", "com.apple.Terminal", "com.apple.Notes",
                    "com.apple.Mail", "com.apple.finder", "com.spotify.client"]
        return (0..<count).map { i in
            WindowPlacement(
                bundleID: apps[i % apps.count], title: "Window \(i + 1)", display: display,
                x: Double(i % 2) * 0.5, y: Double(i % 3) / 3, width: 0.5, height: 1.0 / 3
            )
        }
    }

    @MainActor
    private static func captureSettings(model: SettingsModel, appearance: NSAppearance) throws -> NSBitmapImageRep {
        let hosting = NSHostingView(rootView: SettingsView(model: model))
        hosting.frame = NSRect(origin: .zero, size: settingsSize)
        hosting.appearance = appearance
        // A windowless NSHostingView skips some controls; the window is never ordered front.
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: settingsSize),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.appearance = appearance
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        // SwiftUI applies updates on the next run loop turn; without spinning, the capture is blank or partial.
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        hosting.layoutSubtreeIfNeeded()
        return try capture(hosting, appearance: appearance)
    }

    // MARK: - Setup

    /// Creates the directory; an existing one may only contain files matching our prefixes.
    private static func prepareDirectory(_ dir: URL) throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: dir.path, isDirectory: &isDir) {
            guard isDir.boolValue else {
                throw RenderError(message: "\(dir.path) exists and is not a directory.")
            }
            let entries = try fm.contentsOfDirectory(atPath: dir.path)
            let foreign = entries.filter { name in
                !(name.hasSuffix(".png") && filePrefixes.contains { name.hasPrefix($0) })
            }
            if !foreign.isEmpty {
                throw RenderError(message: "\(dir.path) contains unrelated files (\(foreign.joined(separator: ", "))); refusing to write into it.")
            }
        } else {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    /// Three fictional displays. `screen` only fills `Display.screen`; dimensions are synthetic.
    private static func syntheticDisplays(screen: NSScreen) -> [SyntheticDisplay] {
        func make(_ label: String, _ name: String, _ w: CGFloat, _ h: CGFloat, visibleHeight: CGFloat, primary: Bool) -> SyntheticDisplay {
            SyntheticDisplay(
                label: label,
                display: Display(
                    id: DisplayID(uuid: "render-\(label)"),
                    screen: screen,
                    name: name,
                    frame: NSRect(x: 0, y: 0, width: w, height: h),
                    visibleFrame: NSRect(x: 0, y: 0, width: w, height: visibleHeight),
                    isPrimary: primary
                )
            )
        }
        return [
            make("builtin", "Built-in Retina Display", 1512, 982, visibleHeight: 944, primary: true),
            make("ultrawide", "LG ULTRAWIDE", 3440, 1440, visibleHeight: 1403, primary: false),
            make("dell", "DELL U2723QE", 2560, 1440, visibleHeight: 1403, primary: false),
        ]
    }

    private static func makePanel(
        display: Display, density: GridDensity, icon: NSImage?, title: String,
        selection: GridSelection?, dimmed: Bool, appearance: NSAppearance
    ) -> OverlayPanel {
        let model = GridModel(base: .default, density: density)
        let panel = OverlayPanel(display: display, model: model)
        panel.appearance = appearance
        panel.setTarget(icon: icon, title: title)
        panel.gridView.selection = selection
        panel.gridView.isDimmed = dimmed
        // Never shown (stays at alpha 0); cacheDisplay ignores window alpha.
        return panel
    }

    // MARK: - Capture

    /// Empty RGBA bitmap of `points × scale` pixels; `size` stays in points.
    private static func makeRep(size: NSSize) throws -> NSBitmapImageRep {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int((size.width * scale).rounded()),
            pixelsHigh: Int((size.height * scale).rounded()),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw RenderError(message: "Could not allocate bitmap \(size)")
        }
        rep.size = size
        return rep
    }

    private static func capture(_ view: NSView, appearance: NSAppearance) throws -> NSBitmapImageRep {
        let rep = try makeRep(size: view.bounds.size)
        view.layoutSubtreeIfNeeded()
        appearance.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        return rep
    }

    /// `body` draws in points; since `rep.size` is smaller than its pixel size, the context
    /// already scales user space 2x.
    private static func compose(size: NSSize, _ body: (CGContext) -> Void) throws -> NSBitmapImageRep {
        let rep = try makeRep(size: size)
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            throw RenderError(message: "Could not create graphics context")
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.cgContext.saveGState()
        body(ctx.cgContext)
        ctx.cgContext.restoreGState()
        ctx.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private static func image(from rep: NSBitmapImageRep) -> NSImage {
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }

    // MARK: - Compositions

    /// PreviewWindow content on a mid-gray background.
    private static func renderPreview(size: NSSize, appearance: NSAppearance) throws -> NSBitmapImageRep {
        let preview = PreviewWindow()
        preview.appearance = appearance
        preview.setFrame(NSRect(origin: .zero, size: size), display: false)
        let rep = try capture(preview.contentView!, appearance: appearance)
        return try compose(size: size) { _ in
            NSColor(white: 0.5, alpha: 1).setFill()
            NSRect(origin: .zero, size: size).fill()
            image(from: rep).draw(in: NSRect(origin: .zero, size: size))
        }
    }

    /// Whole screen at 1/3 scale: wallpaper gradient, menu bar strip, preview at the target
    /// frame and the panel with its shadow.
    private static func renderScene(
        display: Display, panelFrame: NSRect, panelImage: NSBitmapImageRep,
        targetFrame: NSRect, appearance: Appearance
    ) throws -> NSBitmapImageRep {
        let screenSize = display.frame.size
        let outSize = NSSize(
            width: (screenSize.width * sceneScale).rounded(),
            height: (screenSize.height * sceneScale).rounded()
        )
        let preview = PreviewWindow()
        preview.appearance = appearance.appearance
        preview.setFrame(targetFrame, display: false)
        let previewRep = try capture(preview.contentView!, appearance: appearance.appearance)

        return try compose(size: outSize) { cg in
            cg.scaleBy(x: sceneScale, y: sceneScale)
            let screenRect = NSRect(origin: .zero, size: screenSize)

            let gradient: NSGradient? = appearance.label == "dark"
                ? NSGradient(
                    starting: NSColor(calibratedRed: 0.06, green: 0.10, blue: 0.28, alpha: 1),
                    ending: NSColor(calibratedRed: 0.05, green: 0.42, blue: 0.48, alpha: 1)
                )
                : NSGradient(
                    starting: NSColor(calibratedRed: 0.55, green: 0.74, blue: 0.95, alpha: 1),
                    ending: NSColor(calibratedWhite: 0.98, alpha: 1)
                )
            gradient?.draw(in: screenRect, angle: 60)

            // Menu bar: the strip above visibleFrame.
            let menuBar = NSRect(
                x: 0, y: display.visibleFrame.maxY,
                width: screenSize.width, height: screenSize.height - display.visibleFrame.maxY
            )
            NSColor(white: appearance.label == "dark" ? 0 : 1, alpha: 0.25).setFill()
            menuBar.fill()

            image(from: previewRep).draw(in: targetFrame)

            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(Theme.Panel.shadowAlpha)
            shadow.shadowBlurRadius = Theme.Panel.shadowRadius
            shadow.shadowOffset = NSSize(width: 0, height: -Theme.Panel.shadowRadius / 4)
            NSGraphicsContext.saveGraphicsState()
            shadow.set()
            image(from: panelImage).draw(in: NSRect(origin: panelFrame.origin, size: panelFrame.size))
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
