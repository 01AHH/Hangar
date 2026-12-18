#!/bin/bash
# Builds Hangar and packages it as a styled installer disk image, like
# LiveWall's: Hangar's icon, an arrow and the Applications folder over the
# amber glow, with the install steps drawn underneath.
#
#   scripts/make-dmg.sh            → dist/Hangar-<version>.dmg
#
# Needs create-dmg (brew install create-dmg).
set -euo pipefail
cd "$(dirname "$0")/.."
command -v create-dmg >/dev/null || { echo "create-dmg not found: brew install create-dmg" >&2; exit 1; }

./scripts/build-app.sh
APP=build/Hangar.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
mkdir -p dist
DMG="dist/Hangar-$VERSION.dmg"
rm -f "$DMG"

echo "▸ Packaging $DMG"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/source"
cp -R "$APP" "$WORK/source/"
# Icon positions match Packaging/make_dmg_background.swift.
swift Packaging/make_dmg_background.swift "$WORK/bg.png" "$WORK/bg@2x.png"
tiffutil -cathidpicheck "$WORK/bg.png" "$WORK/bg@2x.png" -out "$WORK/background.tiff" 2>/dev/null
# The window height includes Finder's title bar, so add it to the 440pt artwork.
create-dmg \
  --volname "Hangar $VERSION" \
  --volicon Assets/AppIcon.icns \
  --background "$WORK/background.tiff" \
  --window-pos 240 160 --window-size 660 468 \
  --icon-size 112 --text-size 13 \
  --icon "Hangar.app" 170 175 --hide-extension "Hangar.app" \
  --app-drop-link 490 175 \
  --no-internet-enable \
  "$DMG" "$WORK/source" >/dev/null
echo "Built $DMG ($(( $(stat -f%z "$DMG") / 1000000 )) MB)"
