# Changelog

All notable changes to SnapScreen are documented in this file.

## [1.0.0] - 2026-12-09

- Native macOS menubar screenshot utility (`LSUIElement`) with global `⌘⇧X` hotkey
- Freeze-frame Retina display capture via `ScreenCaptureKit` with PNG (Retina DPI) and TIFF clipboard output
- Click-to-select window detection and click-and-drag region selection
- Editable selection with 8 corner/edge resize handles, interior move, and arrow-key precision adjustments
- Minimalist crosshair overlay with heavy exterior dimming and pure `15 × 15` pixel magnifier box
- Press `Option` (`⌥`) or toggle the toolbar shadow icon to frame captures with rounded corners and a macOS drop shadow
- Icon-only floating action toolbar (Cancel, Shadow, Save, Copy)
- Version tracking via `VERSION`, `BUILD_NUMBER`, `scripts/bump-version.sh`, menubar display, and `--version` CLI flag
