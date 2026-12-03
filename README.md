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

- **Direct Active-Window Pinning**: Press a global shortcut (`⌃⌥P` by default) to pin or unpin the currently focused window. Uses a live `ScreenCaptureKit` floating mirror when another app is in front, and automatically hands off to the real window when you click it.
- **Scrollable Floating Live Overlay (Picture-in-Picture)**: Press `⌃⌥O` to float a live, resizable `ScreenCaptureKit` preview of the active window above all other windows. Hover for opacity, focus-source, click-through (ghost) mode, and close controls. Even in click-through mode, hovering reveals a compact floating control pill so you can exit click-through or close the overlay at any time. Scrolling over the PiP forwards scroll events to the source app.
- **Window-Bound App Region Overlay**: Press `⌃⌥R` (or choose **Float App Region (Crop)...** in the menu bar) to drag a macOS `⌘⇧4`-style crosshair selection over any app window and float that exact window region—staying locked to that app even when other windows cover it or it moves.
- **Quick Peek (Hide/Show Overlays)**: Press `⌃⌥H` or use the menu bar to temporarily hide/restore all floating overlays at once without losing their layout.
- **Per-Overlay Spaces Control**: Each floating overlay follows across all Spaces by default, with an optional **Follow Across All Spaces** toggle in its menu bar submenu to anchor it to a single Space/Monitor.
- **Hide Menu Bar Icon**: Optionally hide the menu bar icon completely in Settings (reopen Settings anytime via `⌃⌥,` or by relaunching the app).
- **Full Keyboard Shortcuts & Personal Preferences Menu**: Customize every shortcut, default opacity, spawn corner, capture FPS, cursor visibility, border style, HUD notifications, and more from **Settings**:
  - **Pin / Unpin Active Window** (`⌃⌥P`)
  - **Toggle Floating Overlay (PiP)** (`⌃⌥O`)
  - **Float App Region (Crop)** (`⌃⌥R`)
  - **Hide / Show Floating Overlays** (`⌃⌥H`)
  - **Open App Picker** (`⌃⌥A`)
  - **Unpin All Windows** (`⌃⌥U`)
  - **Open Settings** (`⌃⌥,`)
- **Multi-Window Pinning & Menu Bar Control**: Pin multiple windows simultaneously, unpin individual windows or overlays from the menu bar, or unpin everything at once.
- **Subtle Light-Blue Pin Border**: A very subtle, click-through light-blue border tracks pinned windows (width and opacity configurable in Settings).
- **Appearance Customization**: Light, Dark, or System theme modes plus 15 accent colors.

## Requirements & Permissions

- **macOS 13.0 (Ventura) or later**
- **Accessibility permission** (`System Settings → Privacy & Security → Accessibility`) — required to detect, track, and focus windows.
- **Screen Recording permission** (`System Settings → Privacy & Security → Screen & System Audio Recording`) — required for both window pinning and floating Picture-in-Picture / region overlays.

> **Updating from a previous build:** Because GitHub Actions builds are ad-hoc signed, macOS invalidates old privacy entries after each update. Remove the old `AlwaysOnTop (reworked)` entry with the **−** button in both **Accessibility** and **Screen & System Audio Recording**, re-add the new app, and restart it.

### Known macOS Limitations
- **Minimized / closed source windows**: macOS stops rendering minimized windows (the PiP freezes on the last frame until unminimized), and closing a source window ends its capture stream.
- **Scroll forwarding**: Scroll events are forwarded directly to the source app window, though some apps may ignore scroll events when not focused.

## Development Setup

```bash
open AlwaysOnTop.xcodeproj
```

## License

This project is licensed under the MIT License — see [LICENSE](LICENSE) for details.
