#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="SnapScreen"
BUNDLE_ID="com.snapscreen.app"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
INSTALL=false
LAUNCH=false
BUMP_MODE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --install)
            INSTALL=true
            shift
            ;;
        --open)
            LAUNCH=true
            shift
            ;;
        --bump)
            if [[ $# -lt 2 ]]; then
                echo "Missing argument for --bump (expected: build|patch|minor|major)" >&2
                exit 1
            fi
            BUMP_MODE="$2"
            shift 2
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 [--bump build|patch|minor|major] [--install] [--open]" >&2
            exit 1
            ;;
    esac
done

if [[ -n "$BUMP_MODE" ]]; then
    "$ROOT_DIR/scripts/bump-version.sh" "$BUMP_MODE"
else
    "$ROOT_DIR/scripts/bump-version.sh" sync >/dev/null
fi

APP_VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
APP_BUILD="$(tr -d '[:space:]' < "$ROOT_DIR/BUILD_NUMBER")"

echo "Building $APP_NAME v${APP_VERSION} (${APP_BUILD}) (release)..."
cd "$ROOT_DIR"
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
EXECUTABLE="$BIN_DIR/$APP_NAME"
if [[ ! -f "$EXECUTABLE" ]]; then
    echo "Expected executable not found at $EXECUTABLE" >&2
    exit 1
fi

echo "Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$EXECUTABLE" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
swift "$ROOT_DIR/scripts/generate-icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

echo "Signing $APP_BUNDLE (ad-hoc, identifier=$BUNDLE_ID)..."
codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP_BUNDLE"

echo "Built: $APP_BUNDLE (v${APP_VERSION}, build ${APP_BUILD})"

TARGET_APP="$APP_BUNDLE"
if [[ "$INSTALL" == true ]]; then
    echo "Installing to /Applications/$APP_NAME.app..."
    rm -rf "/Applications/$APP_NAME.app"
    cp -R "$APP_BUNDLE" "/Applications/$APP_NAME.app"
    TARGET_APP="/Applications/$APP_NAME.app"
    echo "Installed: $TARGET_APP"
fi

if [[ "$LAUNCH" == true ]]; then
    echo "Launching $TARGET_APP..."
    open "$TARGET_APP"
fi
