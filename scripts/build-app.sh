#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

swift build -c release

APP="/Applications/NotchPulse.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/NotchPulse "$APP/Contents/MacOS/NotchPulse"

# Compile universal MediaRemote bridge dylib (loaded via /usr/bin/perl on macOS 15.4+)
clang -O2 -fobjc-arc -framework Foundation -dynamiclib \
  "$ROOT_DIR/Sources/MediaBridge/MediaBridge.m" \
  -o "$APP/Contents/Resources/libMediaBridge.dylib"

if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
if [ -f "$ROOT_DIR/Resources/antigravity-logo.png" ]; then
  cp "$ROOT_DIR/Resources/antigravity-logo.png" "$APP/Contents/Resources/antigravity-logo.png"
fi

cat > "$APP/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>NotchPulse</string>
    <key>CFBundleExecutable</key>
    <string>NotchPulse</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.NotchPulse</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>NotchPulse</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.6.0</string>
    <key>CFBundleVersion</key>
    <string>7</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>NotchPulse uses Apple Events to read the current Spotify track and control playback.</string>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP"
echo "Built and installed $APP"
