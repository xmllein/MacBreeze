#!/usr/bin/env bash
set -euo pipefail

# Rewrite Casks/macbreeze.rb (and copy it to dist/macbreeze.rb) with the release version
# and the DMG checksums from dist/SHA256SUMS.txt.
#
# Usage:
#   ./scripts/update-homebrew-cask.sh v0.2.0

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PLIST="$ROOT_DIR/assets/macos/Info.plist"
if command -v /usr/libexec/PlistBuddy >/dev/null 2>&1; then
  PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
else
  PLIST_VERSION="$(sed -n '/CFBundleShortVersionString/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}' "$PLIST")"
fi
RAW_VERSION="${1:-${MACBREEZE_VERSION:-v${PLIST_VERSION}}}"
case "$RAW_VERSION" in v*) ;; *) RAW_VERSION="v${RAW_VERSION}" ;; esac
VERSION="${RAW_VERSION#v}"
DIST_DIR="$ROOT_DIR/dist"
SUMS_FILE="$DIST_DIR/SHA256SUMS.txt"
CASK_FILE="$ROOT_DIR/Casks/macbreeze.rb"

ARM_DMG="MacBreeze-${RAW_VERSION}-macos-arm64.dmg"
UNI_DMG="MacBreeze-${RAW_VERSION}-macos-universal.dmg"

SHA_ARM=":no_check"
SHA_INTEL=":no_check"
if [ -f "$SUMS_FILE" ]; then
  FOUND_ARM="$(awk -v f="$ARM_DMG" '$2 == f { print $1 }' "$SUMS_FILE" || true)"
  FOUND_UNI="$(awk -v f="$UNI_DMG" '$2 == f { print $1 }' "$SUMS_FILE" || true)"
  if [ -n "$FOUND_ARM" ]; then SHA_ARM="\"${FOUND_ARM}\""; fi
  if [ -n "$FOUND_UNI" ]; then SHA_INTEL="\"${FOUND_UNI}\""; fi
fi

mkdir -p "$(dirname "$CASK_FILE")"
cat > "$CASK_FILE" <<EOF
cask "macbreeze" do
  arch arm: "arm64", intel: "universal"

  version "${VERSION}"
  sha256 arm:   ${SHA_ARM},
         intel: ${SHA_INTEL}

  url "https://github.com/xmllein/MacBreeze/releases/download/v#{version}/MacBreeze-v#{version}-macos-#{arch}.dmg"
  name "MacBreeze"
  desc "Lightweight native system cleaner and menu bar monitor"
  homepage "https://github.com/xmllein/MacBreeze"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :ventura"

  app "MacBreeze.app"

  uninstall quit: [
    "com.macbreeze.agent",
    "com.macbreeze.main",
  ]

  zap trash: [
    "~/Library/Application Support/MacBreeze",
    "~/Library/Caches/com.macbreeze.agent",
    "~/Library/Caches/com.macbreeze.main",
    "~/Library/Preferences/com.macbreeze.agent.plist",
    "~/Library/Preferences/com.macbreeze.main.plist",
    "~/Library/Preferences/com.macbreeze.privacy.plist",
    "~/Library/Preferences/com.macbreeze.shared.plist",
    "~/Library/Saved Application State/com.macbreeze.main.savedState",
  ]
end
EOF

if [ -d "$DIST_DIR" ]; then
  cp "$CASK_FILE" "$DIST_DIR/macbreeze.rb"
fi

echo "==> Updated Homebrew Cask: ${CASK_FILE} (version ${VERSION})"
