# SnapScreen

A lightweight native macOS menubar screenshot utility built with Swift, AppKit, and `ScreenCaptureKit`.

Press **`⌘ + Shift + X`** from any app to click a window or drag-select a region and copy it directly to your clipboard at full Retina resolution.

## Features

- **Menubar-only (`LSUIElement`)** — lives cleanly in the macOS menu bar with no Dock icon.
- **Global Hotkey (`⌘⇧X`)** — registered via Carbon `RegisterEventHotKey`, so it works system-wide without requiring Accessibility permissions.
- **Freeze-Frame, Smart Window Detection & Interactive Selection**
  - Freezes all displays at full Retina resolution when triggered so transient menus, tooltips, and active window chrome stay intact
  - **Minimalist Overlay** — clean crosshair cursor with heavy darkening outside the active window or selection
  - **Click to Capture Window / Drag to Select Region** — hovering highlights the window under your cursor; click once to snap the selection to that window (or double-click to copy immediately), or click and drag anywhere to draw a custom region
  - **Pixel Magnifier Box** — clean 8× zoomed `15 × 15` pixel grid with center target crosshair while hovering, dragging, or resizing edges
  - **Drop Shadow (`⌥` Option)** — press **`Option`** (or click the shadow toggle on the toolbar) to add rounded corners and a soft macOS drop shadow on a transparent PNG background
  - **Editable Resolution & Aspect Ratio Lock** — shows the live pixel resolution (`W × H`) at the top-left vertex; click either dimension to type exact pixel values, click the lock icon (`🔒`) to lock the current aspect ratio, or **long-press / right-click** the lock icon to pick a preset ratio (`16:9`, `16:10`, `4:3`, `3:2`, `1:1`, `4:5`, `9:16`)
  - **Modify Selection Before Capture** — fine-tune the selection with 8 corner/edge resize handles, drag inside to reposition, drag outside to start fresh, or nudge/resize with arrow keys (`←↑→↓`, `Shift` for 10pt steps, `⌥+Arrows` to resize)
  - **Inline Annotation Suite (Xnip-Style)** — draw directly inside the selection before copying or saving using Rectangle, Ellipse, sculpted Arrow, Line, smooth Bézier Pen, translucent Highlighter, Pixelate/Mosaic redaction, inline Text, and auto-incrementing Numbered Step Callouts (`1`, `2`, `3`…); grab and drag any annotation (blur, numbers, text, arrows, shapes) to reposition it, double-click text to edit in place, nudge with arrow keys, delete with `Delete`/`Backspace`, and Undo/Redo (`⌘Z` / `⇧⌘Z`)
  - **Scrolling Capture (Xnip-Style)** — click the scroll icon on the floating toolbar to unfreeze the selection interior into a pass-through cutout, scroll smoothly in any app while a live stitched preview grows beside it (automatically handling sticky headers, sticky footers, and scrollbars with zero extra permissions), then click Copy / Save (or press `⌘⇧X`) when done
  - **Icon-Only Floating Toolbar** — Annotation Tools, Undo/Redo, Cancel (`Esc`), Shadow (`⌥`), Scroll Capture, Save (`⌘S`), and Copy (`Enter` / `⌘C` / double-click)
- **Retina Clipboard Output** — writes lossless PNG (144 DPI on 2x displays) and TIFF representations directly to `NSPasteboard`.
- **Automatic GitHub Releases Updater & Stale Permission Auto-Clear**
  - Checks [GitHub Releases](https://github.com/pyjamacafe/snapScreen/releases) automatically on launch (rate-limited) or on demand via **Check for Updates…**
  - Streams updates with incremental SHA-256 verification against `SHA256SUMS.txt`, extracts with `ditto`, performs an atomic backup-and-swap, clears Gatekeeper quarantine, fixes POSIX executable permissions, and resets stale `ScreenCapture` TCC entries for ad-hoc signed builds so permissions don't silently fail after upgrading.

## Quick Install (macOS Apple Silicon)

Install or upgrade directly from the latest GitHub Release:

```sh
(
  set -euo pipefail
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  URL="$(curl -fsSL https://api.github.com/repos/pyjamacafe/snapScreen/releases/latest \
    | sed -n 's/.*"browser_download_url": "\([^"]*-macOS-arm64\.zip\)".*/\1/p' | head -n 1)"
  test -n "$URL"
  curl -fL "$URL" -o "$TMP/app.zip"
  ditto -xk "$TMP/app.zip" "$TMP"
  rm -rf "/Applications/SnapScreen.app"
  mv "$TMP/SnapScreen.app" "/Applications/SnapScreen.app"
  xattr -dr com.apple.quarantine "/Applications/SnapScreen.app"
  chmod -R a+rX "/Applications/SnapScreen.app"
  tccutil reset ScreenCapture "com.snapscreen.app" 2>/dev/null || true
  echo "Installed SnapScreen to /Applications/SnapScreen.app"
)
```

### Manual `.dmg` / `.zip` Install

Download the `.dmg` or `.zip` from [Releases](https://github.com/pyjamacafe/snapScreen/releases), move `SnapScreen.app` into `/Applications`, and clear Gatekeeper quarantine:

```sh
xattr -dr com.apple.quarantine "/Applications/SnapScreen.app"
```

If Screen Recording permission appears checked after an upgrade yet captures fail, use **Reset Screen Recording Permission…** from the SnapScreen menubar menu (or run `tccutil reset ScreenCapture com.snapscreen.app`).

## Requirements

- macOS 14.0+ (Sonoma or later)
- **Screen Recording** permission granted to `SnapScreen` in **System Settings → Privacy & Security → Screen & System Audio Recording**
- Xcode / Swift 6 toolchain (only required when building from source)

## Build from Source

```bash
# Build standalone bundle at build/SnapScreen.app
./scripts/build-app.sh

# Build, install to /Applications/SnapScreen.app, and launch
./scripts/build-app.sh --install --open
```

## Versioning & Cutting a Release

Versions are tracked in `VERSION` and `BUILD_NUMBER` and synced into `Resources/Info.plist` and `AppVersion.swift`. Pushing a `vX.Y.Z` tag triggers [`.github/workflows/release.yml`](.github/workflows/release.yml) to run `swift test`, build `SnapScreen.app`, package `.dmg` + `ditto` `.zip` + `SHA256SUMS.txt`, and publish the GitHub Release.

```bash
# Bump version (patch | minor | major | build)
./scripts/bump-version.sh patch

# Commit, tag, and push to trigger GitHub Release workflow
VERSION="$(cat VERSION)"
git add VERSION BUILD_NUMBER Resources/Info.plist Sources/SnapScreenCore/AppVersion.swift CHANGELOG.md
git commit -m "chore: release v${VERSION}"
git tag "v${VERSION}"
git push origin main --tags
```

## Run Tests

```bash
swift test
```
