<p align="center"><img src="site/assets/icon-256.png" width="96" alt=""></p>

<h1 align="center">Parcel</h1>

<p align="center">A grid overlay window manager for macOS.<br>Press a key, drag across the grid, release. The window goes there.</p>

<p align="center">
  <a href="https://ismaildkc.github.io/parcel/">Website</a> ·
  <a href="../../releases/latest">Download</a> ·
  <a href="#build-from-source">Build from source</a>
</p>

<p align="center"><img src="site/assets/hud.png" width="424" alt="The Parcel grid panel: target window name on top, a 6 by 4 grid with a 3 by 2 block selected, modifier key hints below"></p>

## Features

- **Grid overlay on every display.** `⌘⇧D` opens a grid panel on each connected screen. Drag across cells on the display you want; the window moves and resizes on release.
- **Density on demand.** Hold `⌘` for two more rows and columns, `⌥` for three. Double-click fills the display.
- **Retarget without leaving the grid.** `Tab` / `⇧Tab` or `1`–`9` picks another window on the same display.
- **Keyboard shortcuts.** Halves, thirds, quarters, maximize, center and next/previous display, with Rectangle-style defaults. Any grid selection can be saved as its own shortcut.
- **Layouts per display setup.** Save an arrangement for each set of connected displays; Parcel restores it when the displays change.
- **Quiet by design.** Zero idle CPU (no timers, no polling), no network access, one permission.

<p align="center"><img src="site/assets/settings-general-dark.png" width="760" alt="Parcel settings, General page: grid size presets, modifier keys and a live preview of the grid panel"></p>

## Requirements

- macOS 14 Sonoma or later, Apple silicon or Intel
- Accessibility permission (used only to find the focused window and to read and set window positions)

## Install

1. Download the latest `Parcel-x.y.z.dmg` from [Releases](../../releases/latest).
2. Drag **Parcel** to **Applications**.
3. Open Parcel and grant Accessibility when the welcome window asks.

Releases are signed with a Developer ID and notarized by Apple, so they open without warnings and keep the Accessibility permission across updates.

## Build from source

```sh
git clone https://github.com/ismaildkc/parcel.git
cd parcel
cp Config/Local.xcconfig.example Config/Local.xcconfig   # set your signing identity
xcodebuild -project Parcel.xcodeproj -scheme Parcel -configuration Debug build
open build/Debug/Parcel.app
```

Ad-hoc signed builds lose the Accessibility grant on every rebuild. Set a stable signing identity in `Config/Local.xcconfig` (git-ignored) to keep it.

| Command | Purpose |
|---|---|
| `scripts/run.sh` | Build and relaunch (Debug) |
| `scripts/package.sh` | Release build and `dist/Parcel-<version>.dmg` |
| `xcodebuild … test` | Unit tests |
| `Parcel --render-hud <dir>` / `--render-settings <dir>` | Render the HUD or settings window to PNG, offscreen |

No third-party dependencies.

## Configuration

Settings → General, Shortcuts and Layouts cover everything. Settings can be exported and imported from Settings → About as a single `.parcelsettings` file.

## Privacy

Parcel asks only for Accessibility. It does not use Screen Recording, Input Monitoring or the network, and it collects nothing. The app is not sandboxed, because the Accessibility API does not work inside the App Sandbox.

## Feedback

Bug reports and ideas are welcome in [Issues](../../issues).

## License

[MIT](LICENSE)
