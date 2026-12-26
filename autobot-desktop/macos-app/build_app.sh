#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DIST_DIR="$SCRIPT_DIR/dist"
APP_NAME="Optimus Autobots"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
ZIP_PATH="$DIST_DIR/Optimus-Autobots-macOS.zip"
ICONSET_DIR="$DIST_DIR/AppIcon.iconset"

rm -rf "$APP_BUNDLE" "$ICONSET_DIR" "$ZIP_PATH"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" "$ICONSET_DIR"

echo "==> Compiling $APP_NAME (SwiftUI + AppKit arm64)..."
swiftc -O -parse-as-library \
  -framework AppKit \
  -framework SwiftUI \
  -framework CoreGraphics \
  -framework ApplicationServices \
  -framework Vision \
  "$SCRIPT_DIR/Sources/DesktopActions.swift" \
  "$SCRIPT_DIR/Sources/BotAvatarView.swift" \
  "$SCRIPT_DIR/Sources/RichMarkdownView.swift" \
  "$SCRIPT_DIR/Sources/TakeoverHUD.swift" \
  "$SCRIPT_DIR/Sources/ScreenAnnotator.swift" \
  "$SCRIPT_DIR/Sources/CreateBotSheet.swift" \
  "$SCRIPT_DIR/Sources/AutobotBridge.swift" \
  "$SCRIPT_DIR/Sources/OptimusAutobotsApp.swift" \
  -o "$APP_BUNDLE/Contents/MacOS/OptimusAutobots"

echo "==> Generating AppIcon.icns..."
swift "$SCRIPT_DIR/render_icon.swift" "$DIST_DIR/icon_1024.png"
for sz in 16 32 128 256 512; do
  sips -z $sz $sz "$DIST_DIR/icon_1024.png" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
  dbl=$((sz * 2))
  sips -z $dbl $dbl "$DIST_DIR/icon_1024.png" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR" "$DIST_DIR/icon_1024.png"

echo "==> Writing Info.plist..."
cat > "$APP_BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>Optimus Autobots</string>
  <key>CFBundleExecutable</key>
  <string>OptimusAutobots</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.optimus.autobots.desktop</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Optimus Autobots</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.2.5</string>
  <key>CFBundleVersion</key>
  <string>3</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>
      <string>com.optimus.autobots.url</string>
      <key>CFBundleURLSchemes</key>
      <array>
        <string>optimus-autobots</string>
      </array>
    </dict>
  </array>
  <key>NSAppleEventsUsageDescription</key>
  <string>Optimus Autobots uses Apple Events to inspect active apps, send desktop notifications, and run approved automations.</string>
  <key>NSScreenCaptureUsageDescription</key>
  <string>Optimus Autobots captures desktop snapshots when your Autobots inspect your screen.</string>
</dict>
</plist>
PLIST
plutil -lint "$APP_BUNDLE/Contents/Info.plist"

echo "==> Ad-hoc signing $APP_NAME.app..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Creating downloadable zip archive..."
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

echo "==> Built: $APP_BUNDLE"
echo "==> Archive: $ZIP_PATH"
