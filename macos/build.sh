#!/bin/sh
# Builds macos/build/Monoband.app with the tools that come with Xcode: swiftc, sips, iconutil
# and an ad hoc code signature. No package manager, no provisioning profile, no network.
#
#   sh macos/build.sh          build
#   sh macos/build.sh run      build, then open the app
set -eu

cd "$(dirname "$0")"
IOS=../ios/Freeband
APP=build/Monoband.app
BUNDLE_ID=dev.cobanov.freeband.mac
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Fonts"

xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -O \
    -parse-as-library -module-name Freeband \
    Sources/*.swift "$IOS"/Band/*.swift "$IOS"/Data/*.swift "$IOS"/Analytics/*.swift \
    "$IOS/UI/Design/Tokens.generated.swift" \
    "$IOS"/UI/Design/Pixel/*.swift \
    "$IOS/UI/Design/Components/FaceGallery.swift" \
    -o "$APP/Contents/MacOS/Monoband"

cp Info.plist "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"
cp "$IOS"/Resources/Fonts/*.otf "$IOS"/Resources/Fonts/GeistPixel-OFL.txt "$APP/Contents/Resources/Fonts/"

ICONSET="$WORK/Monoband.iconset"
mkdir "$ICONSET"
xcrun swift tools/icon.swift "$IOS/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" "$WORK/icon.png"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$WORK/icon.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size * 2))" "$((size * 2))" "$WORK/icon.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Monoband.icns"

codesign --force --sign - --identifier "$BUNDLE_ID" --options runtime --entitlements Freeband.entitlements "$APP"
codesign --verify --strict "$APP"

echo "Built $(pwd)/$APP"
if [ "${1:-}" = run ]; then open "$APP"; fi
