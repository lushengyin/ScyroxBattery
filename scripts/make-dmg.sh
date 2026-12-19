#!/bin/bash
set -euo pipefail

# Build ScyroxBattery.app (version from VERSION) and package a drag-to-install DMG:
#   dist/ScyroxBattery-<version>.dmg         (ScyroxBattery.app + Applications symlink)
#   dist/ScyroxBattery-<version>.dmg.sha256  (SHA-256 checksum)
#
# Usage: ./scripts/make-dmg.sh [--skip-build]
#   --skip-build  Reuse an existing build/ScyroxBattery.app instead of running ./build.sh

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SKIP_BUILD=0
for arg in "$@"; do
    case "$arg" in
        --skip-build) SKIP_BUILD=1 ;;
        -h|--help)
            sed -n '4,9p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "error: unknown option: $arg" >&2
            exit 2
            ;;
    esac
done

APP_NAME="ScyroxBattery"
if [[ ! -f VERSION ]]; then
    echo "error: VERSION file not found" >&2
    exit 1
fi
VERSION="$(tr -d '[:space:]' < VERSION)"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "error: invalid VERSION '$VERSION' (expected MAJOR.MINOR.PATCH)" >&2
    exit 1
fi

APP_BUNDLE="build/$APP_NAME.app"
if [[ "$SKIP_BUILD" -eq 0 ]]; then
    ./build.sh
fi

if [[ ! -d "$APP_BUNDLE" ]]; then
    echo "error: $APP_BUNDLE not found; run ./build.sh first" >&2
    exit 1
fi

BUNDLE_VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_BUNDLE/Contents/Info.plist")"
if [[ "$BUNDLE_VERSION" != "$VERSION" ]]; then
    echo "error: built app version ($BUNDLE_VERSION) does not match VERSION ($VERSION); rebuild with ./build.sh" >&2
    exit 1
fi

DIST_DIR="dist"
DMG_NAME="$APP_NAME-$VERSION.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
mkdir -p "$DIST_DIR"

STAGE_DIR="$(mktemp -d)"
MOUNT_DIR="$(mktemp -d)"
MOUNTED=0
cleanup() {
    if [[ "$MOUNTED" -eq 1 ]]; then
        hdiutil detach "$MOUNT_DIR" -quiet >/dev/null 2>&1 || hdiutil detach "$MOUNT_DIR" -force -quiet >/dev/null 2>&1 || true
    fi
    rmdir "$MOUNT_DIR" >/dev/null 2>&1 || true
    rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

echo "==> Staging $APP_NAME.app + Applications symlink"
ditto "$APP_BUNDLE" "$STAGE_DIR/$APP_NAME.app"
ln -s /Applications "$STAGE_DIR/Applications"

echo "==> Creating $DMG_PATH"
rm -f "$DMG_PATH" "$DMG_PATH.sha256"
hdiutil create \
    -volname "$APP_NAME $VERSION" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    -fs HFS+ \
    "$DMG_PATH" >/dev/null

echo "==> Verifying DMG mount"
hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT_DIR" "$DMG_PATH" >/dev/null
MOUNTED=1

if [[ ! -d "$MOUNT_DIR/$APP_NAME.app" ]]; then
    echo "error: $APP_NAME.app is missing from the DMG" >&2
    exit 1
fi
if [[ ! -L "$MOUNT_DIR/Applications" || "$(readlink "$MOUNT_DIR/Applications")" != "/Applications" ]]; then
    echo "error: Applications symlink is missing or invalid in the DMG" >&2
    exit 1
fi
MOUNT_VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$MOUNT_DIR/$APP_NAME.app/Contents/Info.plist")"
if [[ "$MOUNT_VERSION" != "$VERSION" ]]; then
    echo "error: app inside DMG reports version $MOUNT_VERSION, expected $VERSION" >&2
    exit 1
fi
codesign --verify --deep --strict "$MOUNT_DIR/$APP_NAME.app"

hdiutil detach "$MOUNT_DIR" >/dev/null
MOUNTED=0

echo "==> Writing checksum"
( cd "$DIST_DIR" && shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256" )
( cd "$DIST_DIR" && shasum -a 256 -c "$DMG_NAME.sha256" >/dev/null )

SHA256="$(awk '{print $1}' "$DMG_PATH.sha256")"
SIZE="$(du -h "$DMG_PATH" | awk '{print $1}')"
echo "==> Built: $DMG_PATH ($SIZE)"
echo "==> SHA256: $SHA256"
