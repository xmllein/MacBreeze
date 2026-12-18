#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/.build/release"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/MacBreeze.app"
AGENT_BUNDLE="$APP_BUNDLE/Contents/Library/LoginItems/MenuBarAgent.app"

echo "==> Building release binaries..."
cd "$ROOT_DIR"
swift build -c release

echo "==> Packaging MacBreeze.app..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"
mkdir -p "$APP_BUNDLE/Contents/Library/LoginItems/MenuBarAgent.app/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Library/LaunchServices"

cp "$BUILD_DIR/MainApp" "$APP_BUNDLE/Contents/MacOS/MacBreeze"
cp "$BUILD_DIR/MenuBarAgent" "$AGENT_BUNDLE/Contents/MacOS/MenuBarAgent"
cp "$BUILD_DIR/PrivilegedHelper" "$APP_BUNDLE/Contents/Library/LaunchServices/com.macbreeze.helper"

mkdir -p "$AGENT_BUNDLE/Contents/Resources"
for bundle in "$BUILD_DIR"/*.bundle; do
  if [ -d "$bundle" ]; then
    cp -R "$bundle" "$APP_BUNDLE/Contents/Resources/"
    cp -R "$bundle" "$AGENT_BUNDLE/Contents/Resources/"
  fi
done

ICON_SRC="$ROOT_DIR/Apps/MainApp/Resources/AppIcon.png"
if [ -f "$ICON_SRC" ] && command -v iconutil >/dev/null 2>&1; then
  ICONSET_TMP="$(mktemp -d)"
  ICONSET_DIR="$ICONSET_TMP/AppIcon.iconset"
  mkdir -p "$ICONSET_DIR"
  sips -z 16 16     "$ICON_SRC" --out "$ICONSET_DIR/icon_16x16.png"      >/dev/null
  sips -z 32 32     "$ICON_SRC" --out "$ICONSET_DIR/icon_16x16@2x.png"   >/dev/null
  sips -z 32 32     "$ICON_SRC" --out "$ICONSET_DIR/icon_32x32.png"      >/dev/null
  sips -z 64 64     "$ICON_SRC" --out "$ICONSET_DIR/icon_32x32@2x.png"   >/dev/null
  sips -z 128 128   "$ICON_SRC" --out "$ICONSET_DIR/icon_128x128.png"    >/dev/null
  sips -z 256 256   "$ICON_SRC" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
  sips -z 256 256   "$ICON_SRC" --out "$ICONSET_DIR/icon_256x256.png"    >/dev/null
  sips -z 512 512   "$ICON_SRC" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null
  iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
  rm -rf "$ICONSET_TMP"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>com.macbreeze.main</string>
  <key>CFBundleName</key>
  <string>MacBreeze</string>
  <key>CFBundleExecutable</key>
  <string>MacBreeze</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

cat > "$AGENT_BUNDLE/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>com.macbreeze.agent</string>
  <key>CFBundleName</key>
  <string>MenuBarAgent</string>
  <key>CFBundleExecutable</key>
  <string>MenuBarAgent</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

echo "==> Done! App bundle created at: $APP_BUNDLE"
echo "    Run MenuBarAgent: open \"$AGENT_BUNDLE\""
echo "    Run MainApp:      open \"$APP_BUNDLE\""
