# Changelog

All notable changes to SnapScreen are documented in this file.

## [1.5.0] - 2026-12-09

- Added drag-to-move for all existing annotations (mosaic/blur boxes re-pixelate live while dragging, step numbers, text labels, arrows, lines, rectangle/ellipse borders, and pen/highlighter strokes)
- Added double-click to re-edit existing text labels in place, arrow-key nudging (`1 pt` / `Shift` `10 pt`), `Delete`/`Backspace` removal of selected annotations, and snapshot-based Undo/Redo (`⌘Z` / `⇧⌘Z`) across moves, edits, and deletions

## [1.4.0] - 2026-12-09

- Added full Xnip-style **inline annotation suite** directly on the selection overlay: Rectangle, Ellipse, sculpted Arrow, Line, smooth Bézier Pen, translucent Highlighter, Pixelate/Mosaic redaction, inline Text editor, and auto-incrementing Numbered Step Callouts (`1`, `2`, `3`…)
- Added contextual color (7 swatches) and stroke-size (S / M / L) sub-bar plus Undo / Redo (`⌘Z` / `⇧⌘Z`)

## [1.3.0] - 2026-12-09

- Added Xnip-style **Scrolling Capture** (`arrow.up.and.down.square` button on the floating toolbar) with pass-through cutout framing, live growing preview sidebar, right-edge scrollbar exclusion, and sticky header/footer overlap stitching (requires no extra permissions)
- Removed the floating post-capture notification toast

## [1.2.0] - 2026-12-09

- Added long-press (and right-click) aspect ratio preset menu on the lock button (`16:9`, `16:10`, `4:3`, `3:2`, `1:1`, `4:5`, `9:16`) that immediately snaps and locks the selection to the chosen ratio

## [1.1.0] - 2026-12-09

- Added editable pixel resolution pill (`W × H`) at the top-left vertex of the selection with an aspect-ratio lock (`🔒`) across text edits, corner/edge handle drags, `⌥ + Arrow` resizing, and new region selections
- Added **Hide Menubar Icon…** option (re-open SnapScreen from Spotlight or Applications to restore the menubar icon, or pass `--show-menubar-icon`)
- Replaced the Copy toolbar button icon with the copy/paste clipboard symbol (`doc.on.clipboard`)

## [1.0.0] - 2026-12-09

- Native macOS menubar screenshot utility (`LSUIElement`) with global `⌘⇧X` hotkey
- Freeze-frame Retina display capture via `ScreenCaptureKit` with PNG (Retina DPI) and TIFF clipboard output
- Click-to-select window detection and click-and-drag region selection
- Editable selection with 8 corner/edge resize handles, interior move, and arrow-key precision adjustments
- Minimalist crosshair overlay with heavy exterior dimming and pure `15 × 15` pixel magnifier box
- Press `Option` (`⌥`) or toggle the toolbar shadow icon to frame captures with rounded corners and a macOS drop shadow
- Icon-only floating action toolbar (Cancel, Shadow, Save, Copy)
- Version tracking via `VERSION`, `BUILD_NUMBER`, `scripts/bump-version.sh`, menubar display, and `--version` CLI flag
