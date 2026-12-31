#!/bin/bash
# Builds the flagship native Swift Findex.app (with Liquid Glass, findex-index & findex-engine)
# and packages it into an unsigned, ad-hoc signed, unnotarized macOS .dmg installer.
# Output: core/build.noindex/release/Findex-<version>-<arch>.dmg
set -euo pipefail
cd "$(dirname "$0")/.."

./build.sh

APP_NAME=$(/usr/libexec/PlistBuddy -c "Print CFBundleName" Resources/Info.plist)
VERSION="${VERSION:-$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)}"
ARCH=$(uname -m)
APP="build.noindex/$APP_NAME.app"
OUT="build.noindex/release"
DMG="$OUT/$APP_NAME-$VERSION-$ARCH.dmg"

if [[ ! -d "$APP" ]]; then
  echo "Missing built app bundle: $APP" >&2
  exit 1
fi

mkdir -p "$OUT"
rm -f "$DMG"

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/findex-dmg.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

echo "==> Staging $APP and /Applications symlink"
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"

echo "==> Creating compressed ULMO DMG at $DMG"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format ULMO "$DMG"

echo "==> Verifying DMG integrity"
hdiutil verify "$DMG"

ls -lh "$DMG"
echo "Packaged flagship native macOS DMG: $DMG"
