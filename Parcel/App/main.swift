import AppKit

// Manual AppKit lifecycle (no `@main`, no storyboard). `delegate` must be held strongly
// because NSApplication.delegate is weak.
let app = NSApplication.shared

// `--render-hud <dir>` / `--render-settings <dir>`: render PNGs for design review and exit.
// Runs before `app.run()` so no status item, hotkeys or permission prompt are set up;
// NSApplication.shared is still needed for AppKit views to draw.
let arguments = CommandLine.arguments

/// Directory after `flag`; nil if absent, exits with usage if the path is missing.
func renderDirectory(flag: String) -> URL? {
    guard let flagIndex = arguments.firstIndex(of: flag) else { return nil }
    guard flagIndex + 1 < arguments.count else {
        FileHandle.standardError.write(Data("usage: Parcel \(flag) <output-directory>\n".utf8))
        exit(1)
    }
    return URL(fileURLWithPath: arguments[flagIndex + 1], isDirectory: true)
}

let hudDirectory = renderDirectory(flag: "--render-hud")
let settingsDirectory = renderDirectory(flag: "--render-settings")
if hudDirectory != nil || settingsDirectory != nil {
    do {
        var files: [URL] = []
        if let hudDirectory {
            files += try HUDRenderer.run(outputDirectory: hudDirectory)
        }
        if let settingsDirectory {
            // Top-level code already runs on the main thread.
            files += try MainActor.assumeIsolated {
                try HUDRenderer.runSettings(outputDirectory: settingsDirectory)
            }
        }
        for file in files {
            print(file.path)
        }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("render failed: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
}

let delegate = AppDelegate()
app.delegate = delegate
app.run()
