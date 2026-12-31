#!/bin/bash
# Builds build/MacYMO-VERSION.dmg.
#   SIGN_IDENTITY   "Developer ID Application: ..." (left out: signed for this Mac only)
#   NOTARY_PROFILE  a notarytool keychain profile (left out: not notarized)
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-1.2.0}"
APP="build/dmg/Install MacYMO.app"
RES="$APP/Contents/Resources"
DMG="build/MacYMO-$VERSION.dmg"

rm -rf build
mkdir -p build/dmg
osacompile -o "$APP" installer/installer.applescript
cc -O2 -Wall -Wextra -Werror -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 \
    -o "$RES/macymo-filter" src/macymo_filter.c -lcups
cp installer/install.sh installer/uninstall.sh ppd/LW450TT.ppd "$RES/"
chmod 755 "$RES/install.sh" "$RES/uninstall.sh"
cp LICENSE build/dmg/LICENSE.txt

PLIST="$APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string io.github.my-hash.macymo.installer "$PLIST"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$PLIST"
plutil -replace LSMinimumSystemVersion -string 13.0 "$PLIST"

sign() {
    if [ -n "${SIGN_IDENTITY:-}" ]; then codesign --force --timestamp "$@" -s "$SIGN_IDENTITY"
    else codesign --force "$@" -s -; fi
}
sign --options runtime --identifier io.github.my-hash.macymo.filter "$RES/macymo-filter"
sign --options runtime "$APP"
codesign --verify --deep --strict "$APP"

hdiutil create -quiet -volname "MacYMO $VERSION" -srcfolder build/dmg -fs HFS+ -format UDZO "$DMG"
sign "$DMG"
if [ -n "${NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
fi
echo "Built $DMG"
