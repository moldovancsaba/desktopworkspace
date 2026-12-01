# Desktop Workspace

A lightweight, native macOS SwiftUI app by **Moldovan Csaba Kft** ([moldovancsaba.com](https://moldovancsaba.com)) for organizing apps into saved desktop layouts, launching them into a fresh Desktop Space, and managing them as a unified workspace.

## Features

- **10 Built-in Tiling Layouts + Capture Current Desktop:** 3 Columns, 2 Top + 1 Bottom, 1 Top + 2 Bottom, 2 Columns, 1 Left + 2 Right, 2 Left + 1 Right, 2×2 Grid, 3 Rows, Full Screen, **Stacked Focus** (for narrower laptop displays), plus one-click **Capture Current Desktop** to save any custom window arrangement.
- **Installed Apps & Open Windows Picker:** Assign any installed macOS app, or pick specific currently open windows by title (e.g., two browser windows side-by-side) with duplicate-window prevention.
- **Companion Resources:** Automatically open URLs, local project folders, or terminal commands alongside each workspace.
- **Two Workspace Modes & Three Space Behaviors:**
  - **Full Screen Tiled** or **Framed Group** (click-through container frame you can move, resize, maximize, or dock to the sidebar).
  - **Current Desktop**, **New Desktop** (Mission Control), or **Virtual Switch** (instantaneous, animation-free switching on the current Space).
- **Smart Overflow Guard & Auto-Lock:** Clamps apps with hardcoded minimum widths inside container bounds, flags constrained slots, and optionally snaps drifted windows back automatically.
- **Global Hotkeys & Session Re-Attach:** `⌥⌘1–9` to launch or focus workspaces from anywhere, `⌥⌘R` (`⌘⇧R` in-app) to Re-Align, and automatic re-attachment to still-open windows across app restarts.
- **Two-Lane Updates:** Direct/GitHub builds check GitHub Releases automatically (`UpdateManager`) and install notarized `.zip` updates in place; Mac App Store builds update via the Mac App Store.

## Requirements

- macOS 14.0 or later
- **Accessibility Permission** (`System Settings → Privacy & Security → Accessibility`) to position/resize windows and create Mission Control Desktops.

## Building & Publishing

```bash
# Build & sign DesktopWorkspace.app
./scripts/build_app.sh

# Build .app, .dmg, .pkg, .zip, and SHA256SUMS.txt
./scripts/package_all.sh

# Run unit tests
swift test
```

See [docs/RELEASE_AND_PUBLISHING_GUIDE.md](docs/RELEASE_AND_PUBLISHING_GUIDE.md) for the full release, notarization, and App Store Connect checklist.

## License & Legal

Released under the [MIT License](LICENSE). See [PRIVACY.md](PRIVACY.md) and [LEGAL.md](LEGAL.md).
