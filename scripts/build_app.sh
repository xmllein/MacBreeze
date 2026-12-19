#!/usr/bin/env bash
set -euo pipefail

# Build and assemble dist/MacBreeze.app from the SwiftPM targets, then sign it.
#
# Usage:
#   ./scripts/build_app.sh
#   MACBREEZE_ARCH=universal ./scripts/build_app.sh
#   MACBREEZE_VERSION=v0.2.0 ./scripts/build_app.sh
#
# Environment:
#   MACBREEZE_BUILD_CONFIG     release (default) or debug
#   MACBREEZE_ARCH             native (default), arm64, x86_64, or universal
#   MACBREEZE_VERSION          version to stamp into both Info.plists (default: assets/macos/Info.plist)
#   MACBREEZE_CODESIGN_IDENTITY
#                              "-" (default, ad-hoc) or e.g. "Developer ID Application: Name (TEAMID)".
#                              A real identity signs with the hardened runtime and a secure timestamp.
#   MACBREEZE_DIST_DIR         output folder (default: dist)
#
# Bundle layout:
#   MacBreeze.app/Contents/MacOS/MacBreeze                                   MainApp
#   MacBreeze.app/Contents/Library/LoginItems/MenuBarAgent.app               MenuBarAgent
#   MacBreeze.app/Contents/Library/LaunchServices/com.macbreeze.helper       PrivilegedHelper
#   MacBreeze.app/Contents/Library/LaunchDaemons/com.macbreeze.helper.plist  launchd plist for SMAppService
#   MacBreeze.app/Contents/Resources/*.bundle                                SwiftPM resources (rules, icon)

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="MacBreeze"
MAIN_BUNDLE_ID="com.macbreeze.main"
AGENT_BUNDLE_ID="com.macbreeze.agent"
HELPER_ID="com.macbreeze.helper"

BUILD_CONFIG="${MACBREEZE_BUILD_CONFIG:-release}"
ARCH_MODE="${MACBREEZE_ARCH:-native}"
DIST_DIR="${MACBREEZE_DIST_DIR:-$ROOT_DIR/dist}"
SIGN_IDENTITY="${MACBREEZE_CODESIGN_IDENTITY:--}"

MAIN_PLIST_SRC="$ROOT_DIR/assets/macos/Info.plist"
AGENT_PLIST_SRC="$ROOT_DIR/assets/macos/MenuBarAgent-Info.plist"
DAEMON_PLIST_SRC="$ROOT_DIR/assets/macos/${HELPER_ID}.plist"
# Photos library access for Similar Photos (required under the hardened runtime).
MAIN_ENTITLEMENTS="$ROOT_DIR/assets/macos/MainApp.entitlements"
ICON_SRC="$ROOT_DIR/Apps/MainApp/Resources/AppIcon.png"

PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$MAIN_PLIST_SRC")"
RAW_VERSION="${MACBREEZE_VERSION:-v${PLIST_VERSION}}"
VERSION="${RAW_VERSION#v}"

APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
AGENT_BUNDLE="$APP_BUNDLE/Contents/Library/LoginItems/MenuBarAgent.app"
HELPER_PATH="$APP_BUNDLE/Contents/Library/LaunchServices/${HELPER_ID}"
DAEMON_PLIST_PATH="$APP_BUNDLE/Contents/Library/LaunchDaemons/${HELPER_ID}.plist"

case "$ARCH_MODE" in
  native)
    echo "==> Building ${APP_NAME} v${VERSION} (${BUILD_CONFIG}, native)..."
    swift build --package-path "$ROOT_DIR" -c "$BUILD_CONFIG"
    BIN_DIR="$(swift build --package-path "$ROOT_DIR" -c "$BUILD_CONFIG" --show-bin-path)"
    ;;
  arm64|x86_64)
    echo "==> Building ${APP_NAME} v${VERSION} (${BUILD_CONFIG}, ${ARCH_MODE})..."
    swift build --package-path "$ROOT_DIR" -c "$BUILD_CONFIG" --arch "$ARCH_MODE"
    BIN_DIR="$(swift build --package-path "$ROOT_DIR" -c "$BUILD_CONFIG" --arch "$ARCH_MODE" --show-bin-path)"
    ;;
  universal)
    # Build each architecture separately with SwiftPM and combine with lipo.
    # Passing `--arch arm64 --arch x86_64` in one invocation delegates to XCBuild,
    # which fails on Swift 6 language mode targets on Xcode 16 / macOS 15.
    echo "==> Building ${APP_NAME} v${VERSION} (${BUILD_CONFIG}, arm64)..."
    swift build --package-path "$ROOT_DIR" -c "$BUILD_CONFIG" --arch arm64
    BIN_DIR_ARM64="$(swift build --package-path "$ROOT_DIR" -c "$BUILD_CONFIG" --arch arm64 --show-bin-path)"

    echo "==> Building ${APP_NAME} v${VERSION} (${BUILD_CONFIG}, x86_64)..."
    swift build --package-path "$ROOT_DIR" -c "$BUILD_CONFIG" --arch x86_64
    BIN_DIR_X86="$(swift build --package-path "$ROOT_DIR" -c "$BUILD_CONFIG" --arch x86_64 --show-bin-path)"

    BIN_DIR="$BIN_DIR_ARM64"
    ;;
  *) echo "Unknown MACBREEZE_ARCH: $ARCH_MODE (use native, arm64, x86_64, or universal)" >&2; exit 2 ;;
esac

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p \
  "$APP_BUNDLE/Contents/MacOS" \
  "$APP_BUNDLE/Contents/Resources" \
  "$AGENT_BUNDLE/Contents/MacOS" \
  "$AGENT_BUNDLE/Contents/Resources" \
  "$(dirname "$HELPER_PATH")" \
  "$(dirname "$DAEMON_PLIST_PATH")"

if [ "$ARCH_MODE" = "universal" ]; then
  echo "==> Creating universal binaries with lipo..."
  lipo -create "$BIN_DIR_ARM64/MainApp" "$BIN_DIR_X86/MainApp" -output "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
  lipo -create "$BIN_DIR_ARM64/MenuBarAgent" "$BIN_DIR_X86/MenuBarAgent" -output "$AGENT_BUNDLE/Contents/MacOS/MenuBarAgent"
  lipo -create "$BIN_DIR_ARM64/PrivilegedHelper" "$BIN_DIR_X86/PrivilegedHelper" -output "$HELPER_PATH"
else
  cp "$BIN_DIR/MainApp" "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
  cp "$BIN_DIR/MenuBarAgent" "$AGENT_BUNDLE/Contents/MacOS/MenuBarAgent"
  cp "$BIN_DIR/PrivilegedHelper" "$HELPER_PATH"
fi
chmod +x "$APP_BUNDLE/Contents/MacOS/${APP_NAME}" "$AGENT_BUNDLE/Contents/MacOS/MenuBarAgent" "$HELPER_PATH"

cp "$MAIN_PLIST_SRC" "$APP_BUNDLE/Contents/Info.plist"
cp "$AGENT_PLIST_SRC" "$AGENT_BUNDLE/Contents/Info.plist"
# MainApp registers the helper with SMAppService.daemon(plistName:), which reads this plist.
# Its BundleProgram (relative to the .app) must match HELPER_PATH above.
cp "$DAEMON_PLIST_SRC" "$DAEMON_PLIST_PATH"
plutil -lint "$DAEMON_PLIST_PATH" >/dev/null
for plist in "$APP_BUNDLE/Contents/Info.plist" "$AGENT_BUNDLE/Contents/Info.plist"; do
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "$plist"
done

# SwiftPM resource bundles (JunkCleanKit rules, MainApp icon). Both processes load the rules.
shopt -s nullglob
for bundle in "$BIN_DIR"/*.bundle "$BIN_DIR"/*.resources; do
  cp -R "$bundle" "$APP_BUNDLE/Contents/Resources/"
  cp -R "$bundle" "$AGENT_BUNDLE/Contents/Resources/"
done
shopt -u nullglob

if [ -f "$ICON_SRC" ] && command -v iconutil >/dev/null 2>&1; then
  echo "==> Generating AppIcon.icns..."
  ICONSET_TMP="$(mktemp -d)"
  ICONSET_DIR="$ICONSET_TMP/AppIcon.iconset"
  mkdir -p "$ICONSET_DIR"
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$ICON_SRC" --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    if [ "$double" -le 512 ]; then
      sips -z "$double" "$double" "$ICON_SRC" --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
    fi
  done
  iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
  cp "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$AGENT_BUNDLE/Contents/Resources/AppIcon.icns"
  rm -rf "$ICONSET_TMP"
fi

# Sign from the inside out: helper, then the agent app, then the main app (which seals the
# LaunchDaemons plist). The helper accepts XPC clients by these signing identifiers: with a real
# identity, signed by the same team; ad-hoc, pinned to the cdhash of the bundled MainApp and
# MenuBarAgent. So re-sign all three together, never one of them alone.
echo "==> Signing with identity '${SIGN_IDENTITY}'..."
if [ "$SIGN_IDENTITY" = "-" ]; then
  SIGN_ARGS=(--force --sign -)
else
  SIGN_ARGS=(--force --options runtime --timestamp --sign "$SIGN_IDENTITY")
fi
codesign "${SIGN_ARGS[@]}" --identifier "$HELPER_ID" "$HELPER_PATH"
codesign "${SIGN_ARGS[@]}" --identifier "$AGENT_BUNDLE_ID" "$AGENT_BUNDLE"
codesign "${SIGN_ARGS[@]}" --identifier "$MAIN_BUNDLE_ID" --entitlements "$MAIN_ENTITLEMENTS" "$APP_BUNDLE"

if [ "$SIGN_IDENTITY" != "-" ]; then
  echo "==> Verifying signature..."
  codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
fi

echo "==> Done: $APP_BUNDLE"
echo "    Open the app:        open \"$APP_BUNDLE\""
echo "    Menu bar agent only: open \"$AGENT_BUNDLE\""
