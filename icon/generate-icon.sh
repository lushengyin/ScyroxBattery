#!/bin/bash
# Regenerates the ScyroxBattery app icon from source artwork.
#   icon/AppIcon-1024.png     - 1024x1024 master
#   Resources/AppIcon.icns    - compiled icon bundled into the app
#   icon/icon-preview.png     - review sheet (light/dark + small sizes)
set -euo pipefail

cd "$(dirname "$0")/.."

MASTER="icon/AppIcon-1024.png"
ICONSET="$(mktemp -d)/AppIcon.iconset"
trap 'rm -rf "$(dirname "$ICONSET")"' EXIT

echo "==> Drawing 1024x1024 master"
swift icon/make-icon.swift "$MASTER"

echo "==> Building iconset"
mkdir -p "$ICONSET"

make_size() {
    local px="$1" name="$2"
    sips -z "$px" "$px" "$MASTER" --out "$ICONSET/$name" >/dev/null
}

make_size 16   icon_16x16.png
make_size 32   icon_16x16@2x.png
make_size 32   icon_32x32.png
make_size 64   icon_32x32@2x.png
make_size 128  icon_128x128.png
make_size 256  icon_128x128@2x.png
make_size 256  icon_256x256.png
make_size 512  icon_256x256@2x.png
make_size 512  icon_512x512.png
make_size 1024 icon_512x512@2x.png

echo "==> Compiling AppIcon.icns"
mkdir -p Resources
iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns

echo "==> Rendering preview sheet"
if python3 -c "import PIL" >/dev/null 2>&1; then
    python3 icon/make-preview.py "$MASTER" icon/icon-preview.png
else
    echo "    (PIL not installed - skipping icon/icon-preview.png)"
fi

echo "==> Done: Resources/AppIcon.icns"
