#!/bin/sh
# The pixel faces (docs/PIXEL-FACES.md): the Swift code writes each face's file and previews, and the
# Python reference reads them with its own parser and checks them. No band, no network, nothing installed.
#
#   sh macos/tests/faces/run.sh          check, then the self-test of the checker
#   sh macos/tests/faces/run.sh sheet    the same, then write design/PixelFaces.png
set -eu

cd "$(dirname "$0")"
F=../../../ios/Freeband/Band
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT

xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
    $F/PixelFace.swift $F/PixelFaceCanvas.swift $F/PixelFaceScenes.swift \
    $F/PhotoFace.swift $F/PhotoLayout.swift $F/PhotoPalette.swift main.swift -o "$OUT/faces"
"$OUT/faces" "$OUT" > "$OUT/report.txt"
python3 faces_ref.py check "$OUT"
python3 faces_ref.py selftest "$OUT"
python3 -B photo_ref.py "$OUT"
if [ "${1:-}" = sheet ]; then
    python3 faces_ref.py sheet "$OUT" ../../../design/PixelFaces.png
fi
