#!/bin/bash
# Builds build/Hangar.app from source. Installs nothing.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
app=build/Hangar.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp .build/release/Hangar "$app/Contents/MacOS/Hangar"
# App icon (regenerate with: swift scripts/make-icon.swift)
if [ -f Assets/AppIcon.icns ]; then
  mkdir -p "$app/Contents/Resources"
  cp Assets/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
fi
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.hangar.launcher</string>
  <key>CFBundleName</key><string>Hangar</string>
  <key>CFBundleExecutable</key><string>Hangar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>0.3</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Hangar opens each Claude Code session in a Terminal window and slides it in beside the wing.</string>
</dict></plist>
PLIST
# Sign so macOS keeps the Accessibility grant across rebuilds (see scripts/sign.sh).
"$(dirname "$0")/sign.sh" "$app"
echo "Built $app"
