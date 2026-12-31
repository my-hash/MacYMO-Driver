#!/bin/bash
# Builds build/MacYMO-VERSION.dmg.
#   SIGN_IDENTITY   "Developer ID Application: ..." (left out: signed for this Mac only)
#   NOTARY_PROFILE  a notarytool keychain profile (left out: not notarized)
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-1.2.0}"
APP="build/dmg/Install MacYMO.app"
RES="$APP/Contents/Resources"
LABELS="$RES/MacYMO Labels.app"
SERVER="$RES/MacYMO Server.app"
DMG="build/MacYMO-$VERSION.dmg"

rm -rf build
mkdir -p build/dmg
osacompile -o "$APP" installer/installer.applescript
cc -O2 -Wall -Wextra -Werror -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 \
    -o "$RES/macymo-filter" src/macymo_filter.c -lcups
cp installer/install.sh installer/uninstall.sh ppd/LW450TT.ppd "$RES/"
osacompile -o "$LABELS" installer/labels.applescript
cp installer/labels.sh ppd/LW450TT.ppd "$LABELS/Contents/Resources/"
chmod 755 "$LABELS/Contents/Resources/labels.sh"
chmod 755 "$RES/install.sh" "$RES/uninstall.sh"

universal() {  # OUTPUT SOURCE...
    for arch in arm64 x86_64; do
        swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" "${@:2}" -o "build/$arch"
    done
    lipo -create build/arm64 build/x86_64 -output "$1"
    rm build/arm64 build/x86_64
}
mkdir -p "$SERVER/Contents/MacOS" "$SERVER/Contents/Resources"
universal "$SERVER/Contents/MacOS/MacYMOService" server/service/*.swift
universal "$SERVER/Contents/MacOS/MacYMOServer" -parse-as-library server/app/MacYMOServerApp.swift server/service/Settings.swift
cp server/app/Info.plist "$SERVER/Contents/"
cp server/app/*.png server/agent.plist "$SERVER/Contents/Resources/"
cp server/server.sh "$SERVER/Contents/Resources/"
cp server/server.sh "$RES/"
chmod 755 "$RES/server.sh" "$SERVER/Contents/Resources/server.sh"
cp LICENSE build/dmg/LICENSE.txt

identify() {
    plutil -replace CFBundleIdentifier -string "io.github.my-hash.macymo.$2" "$1/Contents/Info.plist"
    plutil -replace CFBundleShortVersionString -string "$VERSION" "$1/Contents/Info.plist"
    plutil -replace LSMinimumSystemVersion -string 13.0 "$1/Contents/Info.plist"
    rm -f "$1/Contents/Resources/applet.icns"
    cp icon/Assets.car icon/AppIcon.icns "$1/Contents/Resources/"
    plutil -replace CFBundleIconFile -string AppIcon "$1/Contents/Info.plist"
    plutil -replace CFBundleIconName -string AppIcon "$1/Contents/Info.plist"
}
identify "$APP" installer
identify "$LABELS" labels
identify "$SERVER" server

sign() {
    if [ -n "${SIGN_IDENTITY:-}" ]; then codesign --force --timestamp "$@" -s "$SIGN_IDENTITY"
    else codesign --force "$@" -s -; fi
}
sign --options runtime --identifier io.github.my-hash.macymo.filter "$RES/macymo-filter"
sign --options runtime "$LABELS"
sign --options runtime --identifier io.github.my-hash.macymo.service "$SERVER/Contents/MacOS/MacYMOService"
sign --options runtime "$SERVER"
sign --options runtime "$APP"
codesign --verify --deep --strict "$APP"

hdiutil create -quiet -volname "MacYMO $VERSION" -srcfolder build/dmg -fs HFS+ -format UDZO "$DMG"
sign "$DMG"
if [ -n "${NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
fi
echo "Built $DMG"
