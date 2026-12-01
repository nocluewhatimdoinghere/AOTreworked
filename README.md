# AlwaysOnTop (reworked)

<div align="center">
  <img src="https://img.shields.io/badge/macOS-13.0+-blue?style=for-the-badge&logo=apple" alt="macOS 13.0+">
  <img src="https://img.shields.io/badge/Swift-5.5+-orange?style=for-the-badge&logo=swift" alt="Swift 5.5+">
</div>

<div align="center">
  <h3>Keep your most important windows always visible on macOS</h3>
  <p>A lightweight, reworked macOS menu-bar utility that pins your active window directly with a keyboard shortcut or floats a live Picture-in-Picture overlay without stealing focus.</p>
</div>

## Features

- **Direct Active-Window Pinning**: Press a global shortcut (`⌃⌥P` by default) to immediately pin or unpin the currently focused window—no picker required.
- **True Floating Live Overlay (Picture-in-Picture)**: Press `⌃⌥O` to float a live, non-focus-stealing `ScreenCaptureKit` preview of the active window above all other windows, with hover controls for opacity and click-through (ghost) mode.
- **Cropped Screen Region Overlay**: Press `⌃⌥R` (or choose **Float Screen Region (Crop)...** in the menu bar) to drag a macOS `⌘⇧4`-style crosshair selection and float just that live region.
- **Quick Peek (Hide/Show Overlays)**: Press `⌃⌥H` or use the menu bar to temporarily hide/restore all floating overlays at once without losing their layout.
- **Per-Overlay Spaces Control**: Each floating overlay follows across all Spaces by default, with an optional **Follow Across All Spaces** toggle in its menu bar submenu to anchor it to a single Space/Monitor.
- **Hide Menu Bar Icon**: Optionally hide the menu bar icon completely in Settings (reopen Settings anytime via `⌃⌥,` or by relaunching the app).
- **Full Keyboard Shortcuts Menu**: Customize every shortcut (and reset to defaults) from **Settings**:
  - **Pin / Unpin Active Window** (`⌃⌥P`)
  - **Toggle Floating Overlay (PiP)** (`⌃⌥O`)
  - **Float Screen Region (Crop)** (`⌃⌥R`)
  - **Hide / Show Floating Overlays** (`⌃⌥H`)
  - **Open App Picker** (`⌃⌥A`)
  - **Unpin All Windows** (`⌃⌥U`)
  - **Open Settings** (`⌃⌥,`)
- **Multi-Window Pinning & Menu Bar Control**: Pin multiple windows simultaneously, unpin individual windows or overlays from the menu bar, or unpin everything at once.
- **Subtle Light-Blue Pin Border**: A very subtle, click-through light-blue border tracks pinned windows (can be toggled in Settings).
- **Non-Focus-Stealing & Auto-Refreshing**: Removes aggressive AppleScript focus-stealing loops and automatically updates running apps as they launch or quit.
- **Appearance Customization**: Light, Dark, or System theme modes plus 15 accent colors.

## Requirements

- **macOS 13.0 (Ventura) or later**
- **Accessibility permissions** (required for detecting and pinning active windows)
- **Screen Recording permissions** (optional — only needed for Floating Live Overlay / PiP mode)

## Development Setup

```bash
open AlwaysOnTop.xcodeproj
```

## License

This project is licensed under the MIT License — see [LICENSE](LICENSE) for details.
