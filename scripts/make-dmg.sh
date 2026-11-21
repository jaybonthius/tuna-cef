#!/usr/bin/env bash
# Ad-hoc signs Tuna.app and packs it into a compressed disk image together
# with an /Applications link and CEF's licence notices.
#
#   scripts/make-dmg.sh build/Release/Tuna.app CEF_ROOT OUTPUT.dmg
set -euo pipefail

app=$1
cef_root=$2
dmg=$3

# Sign from the inside out. Ad-hoc signatures ("-") are not trusted by
# Gatekeeper, but a complete, valid signature is what lets macOS open the app
# after the quarantine flag is removed (Apple Silicon refuses unsigned code).
framework="$app/Contents/Frameworks/Chromium Embedded Framework.framework"
find "$framework/Versions/A/Libraries" -name '*.dylib' -print0 |
  xargs -0 codesign --force --sign - --timestamp=none
codesign --force --sign - --timestamp=none "$framework"
for helper in "$app"/Contents/Frameworks/*Helper*.app; do
  codesign --force --sign - --timestamp=none "$helper"
done
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"

staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
ditto "$app" "$staging/$(basename "$app")"
ln -s /Applications "$staging/Applications"
mkdir "$staging/Licenses"
cp "$cef_root/LICENSE.txt" "$staging/Licenses/CEF-LICENSE.txt"
cp "$cef_root/CREDITS.html" "$staging/Licenses/Chromium-CREDITS.html"

rm -f "$dmg"
hdiutil create -volname Tuna -srcfolder "$staging" -fs HFS+ -format UDZO -ov "$dmg"
hdiutil verify "$dmg"
