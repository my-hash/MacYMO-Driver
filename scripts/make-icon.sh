#!/bin/bash
# Compiles icon/AppIcon.icon (open it in Icon Composer) into the two files the
# apps use. Needs the full Xcode; build-dmg.sh uses the compiled files as they are.
set -euo pipefail
cd "$(dirname "$0")/../icon"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
xcrun actool AppIcon.icon --compile "$work" --platform macosx --minimum-deployment-target 26.0 \
    --app-icon AppIcon --output-partial-info-plist "$work/partial.plist" \
    --output-format human-readable-text --errors --warnings
cp "$work/Assets.car" "$work/AppIcon.icns" .
