#!/usr/bin/env bash
set -euo pipefail

# Build, sign, notarize, and package MacBreeze for GitHub Releases (.dmg + .zip + SHA256SUMS.txt).
#
# Usage:
#   ./scripts/release.sh v0.2.0
#   MACBREEZE_ARCH=arm64 ./scripts/release.sh v0.2.0
#   MACBREEZE_ARCH=universal MACBREEZE_CLEAN_DIST=0 ./scripts/release.sh v0.2.0
#
# Signing and notarization are optional and turned on by environment variables:
#   MACBREEZE_CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#   Notarization credentials, one of:
#     1. Keychain profile (recommended locally):
#        MACBREEZE_NOTARY_PROFILE="macbreeze-notary"
#        (create it with: xcrun notarytool store-credentials "macbreeze-notary" --apple-id ... --team-id ... --password ...)
#     2. Apple ID and app-specific password (CI):
#        APPLE_ID="..." APPLE_TEAM_ID="..." APPLE_APP_SPECIFIC_PASSWORD="..."
#     3. App Store Connect API key:
#        APPLE_API_KEY_PATH="/path/to/AuthKey_XXXX.p8" APPLE_API_KEY_ID="XXXX" APPLE_API_ISSUER="uuid"
# Without an identity the app is signed ad-hoc and not notarized: fine for testing, but
# Gatekeeper will ask users to approve it in System Settings.

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="MacBreeze"
PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/assets/macos/Info.plist")"
RAW_VERSION="${1:-${MACBREEZE_VERSION:-v${PLIST_VERSION}}}"
case "$RAW_VERSION" in v*) ;; *) RAW_VERSION="v${RAW_VERSION}" ;; esac
ARCH_MODE="${MACBREEZE_ARCH:-universal}"
CLEAN_DIST="${MACBREEZE_CLEAN_DIST:-1}"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
DMG_STAGING="$DIST_DIR/dmg-staging"
SIGN_IDENTITY="${MACBREEZE_CODESIGN_IDENTITY:--}"

if [ "$CLEAN_DIST" = "1" ]; then
  rm -rf "$DIST_DIR"
else
  rm -rf "$APP_BUNDLE" "$DMG_STAGING"
fi
mkdir -p "$DIST_DIR"

MACBREEZE_BUILD_CONFIG=release \
MACBREEZE_ARCH="$ARCH_MODE" \
MACBREEZE_VERSION="$RAW_VERSION" \
MACBREEZE_CODESIGN_IDENTITY="$SIGN_IDENTITY" \
MACBREEZE_DIST_DIR="$DIST_DIR" \
  "$ROOT_DIR/scripts/build_app.sh"

NOTARY_ARGS=()
if [ "$SIGN_IDENTITY" != "-" ]; then
  if [ -n "${MACBREEZE_NOTARY_PROFILE:-}" ]; then
    NOTARY_ARGS=(--keychain-profile "$MACBREEZE_NOTARY_PROFILE")
  elif [ -n "${APPLE_API_KEY_PATH:-}" ] && [ -n "${APPLE_API_KEY_ID:-}" ] && [ -n "${APPLE_API_ISSUER:-}" ]; then
    NOTARY_ARGS=(--key "$APPLE_API_KEY_PATH" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER")
  elif [ -n "${APPLE_ID:-}" ] && [ -n "${APPLE_TEAM_ID:-}" ] && [ -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]; then
    NOTARY_ARGS=(--apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD")
  fi
fi

ARCHIVE_BASE="${APP_NAME}-${RAW_VERSION}-macos-${ARCH_MODE}"
ZIP_PATH="$DIST_DIR/${ARCHIVE_BASE}.zip"
DMG_PATH="$DIST_DIR/${ARCHIVE_BASE}.dmg"

echo "==> Creating ZIP archive: ${ZIP_PATH}"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

if [ "${#NOTARY_ARGS[@]}" -gt 0 ]; then
  echo "==> Notarizing ${APP_NAME}.app..."
  xcrun notarytool submit "$ZIP_PATH" "${NOTARY_ARGS[@]}" --wait
  xcrun stapler staple "$APP_BUNDLE"
  xcrun stapler validate "$APP_BUNDLE"

  echo "==> Re-packing the stapled app into ZIP..."
  rm -f "$ZIP_PATH"
  ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

  echo "==> Checking Gatekeeper acceptance..."
  spctl --assess --type execute --verbose=2 "$APP_BUNDLE"
elif [ "$SIGN_IDENTITY" != "-" ]; then
  echo "==> No notarization credentials set: skipping notarization."
fi

echo "==> Creating DMG: ${DMG_PATH}"
rm -rf "$DMG_STAGING"
mkdir -p "$DMG_STAGING"
cp -R "$APP_BUNDLE" "$DMG_STAGING/"
ln -s /Applications "$DMG_STAGING/Applications"
hdiutil create \
  -volname "${APP_NAME} ${RAW_VERSION}" \
  -srcfolder "$DMG_STAGING" \
  -ov \
  -format UDZO \
  "$DMG_PATH"
rm -rf "$DMG_STAGING"

if [ "$SIGN_IDENTITY" != "-" ]; then
  echo "==> Signing DMG..."
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"
fi

if [ "${#NOTARY_ARGS[@]}" -gt 0 ]; then
  echo "==> Notarizing DMG..."
  xcrun notarytool submit "$DMG_PATH" "${NOTARY_ARGS[@]}" --wait
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
fi

echo "==> Writing SHA256SUMS.txt..."
(
  cd "$DIST_DIR"
  shopt -s nullglob
  FILES=( *.dmg *.zip )
  shasum -a 256 "${FILES[@]}" > SHA256SUMS.txt
)

echo "==> Release artifacts in ${DIST_DIR}:"
ls -lh "$DIST_DIR"/*.dmg "$DIST_DIR"/*.zip "$DIST_DIR/SHA256SUMS.txt"
