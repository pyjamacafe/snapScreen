#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION_FILE="$ROOT_DIR/VERSION"
BUILD_FILE="$ROOT_DIR/BUILD_NUMBER"
PLIST_FILE="$ROOT_DIR/Resources/Info.plist"
SWIFT_VERSION_FILE="$ROOT_DIR/Sources/SnapScreenCore/AppVersion.swift"

usage() {
    cat <<EOF
Usage: $(basename "$0") <command> [args]

Commands:
  show                   Print current version and build number
  sync                   Sync Info.plist and AppVersion.swift from VERSION and BUILD_NUMBER
  build                  Increment BUILD_NUMBER only and sync
  patch                  Bump patch version (X.Y.Z+1), increment BUILD_NUMBER, and sync
  minor                  Bump minor version (X.Y+1.0), increment BUILD_NUMBER, and sync
  major                  Bump major version (X+1.0.0), increment BUILD_NUMBER, and sync
  set <X.Y.Z> [build]    Set explicit semver (and optional build number) and sync
EOF
}

if [[ ! -f "$VERSION_FILE" || ! -f "$BUILD_FILE" ]]; then
    echo "Missing VERSION or BUILD_NUMBER at project root." >&2
    exit 1
fi

CURRENT_VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
CURRENT_BUILD="$(tr -d '[:space:]' < "$BUILD_FILE")"

validate_semver() {
    if [[ ! "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "Invalid semantic version: '$1' (expected X.Y.Z)" >&2
        exit 1
    fi
}

validate_build() {
    if [[ ! "$1" =~ ^[0-9]+$ ]]; then
        echo "Invalid build number: '$1' (expected non-negative integer)" >&2
        exit 1
    fi
}

validate_semver "$CURRENT_VERSION"
validate_build "$CURRENT_BUILD"

CMD="${1:-show}"
NEW_VERSION="$CURRENT_VERSION"
NEW_BUILD="$CURRENT_BUILD"

IFS='.' read -r MAJOR MINOR PATCH <<< "$CURRENT_VERSION"

case "$CMD" in
    show)
        echo "v${CURRENT_VERSION} (${CURRENT_BUILD})"
        exit 0
        ;;
    sync)
        ;;
    build)
        NEW_BUILD="$((CURRENT_BUILD + 1))"
        ;;
    patch)
        NEW_VERSION="${MAJOR}.${MINOR}.$((PATCH + 1))"
        NEW_BUILD="$((CURRENT_BUILD + 1))"
        ;;
    minor)
        NEW_VERSION="${MAJOR}.$((MINOR + 1)).0"
        NEW_BUILD="$((CURRENT_BUILD + 1))"
        ;;
    major)
        NEW_VERSION="$((MAJOR + 1)).0.0"
        NEW_BUILD="$((CURRENT_BUILD + 1))"
        ;;
    set)
        if [[ $# -lt 2 ]]; then
            usage >&2
            exit 1
        fi
        validate_semver "$2"
        NEW_VERSION="$2"
        if [[ $# -ge 3 ]]; then
            validate_build "$3"
            NEW_BUILD="$3"
        else
            NEW_BUILD="$((CURRENT_BUILD + 1))"
        fi
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    *)
        echo "Unknown command: $CMD" >&2
        usage >&2
        exit 1
        ;;
esac

printf '%s\n' "$NEW_VERSION" > "$VERSION_FILE"
printf '%s\n' "$NEW_BUILD" > "$BUILD_FILE"

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $NEW_VERSION" "$PLIST_FILE"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $NEW_BUILD" "$PLIST_FILE"

NEW_VERSION="$NEW_VERSION" NEW_BUILD="$NEW_BUILD" perl -0777 -i -pe '
    s/(public static let fallbackMarketingVersion = )"[^"]*"/$1"$ENV{NEW_VERSION}"/g;
    s/(public static let fallbackBuildNumber = )"[^"]*"/$1"$ENV{NEW_BUILD}"/g;
' "$SWIFT_VERSION_FILE"

if [[ "$CMD" == "sync" ]]; then
    echo "Synced version: v${NEW_VERSION} (${NEW_BUILD})"
else
    echo "Updated version: v${CURRENT_VERSION} (${CURRENT_BUILD}) -> v${NEW_VERSION} (${NEW_BUILD})"
fi
