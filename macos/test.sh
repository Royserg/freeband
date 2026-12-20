#!/bin/sh
# Every check of the Mac app that runs without a band, without Bluetooth and without the
# user's Keychain or an account: the harnesses of macos/tests, then the app bundle.
#
#   sh macos/test.sh
set -eu

cd "$(dirname "$0")"
F=../ios/Freeband
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
SWIFTC="xcrun --sdk macosx swiftc -swift-version 5 -target $(uname -m)-apple-macos14.0"

echo "== scanner"
$SWIFTC Sources/MacScanner.swift tests/scanner/main.swift -o "$OUT/scanner"
"$OUT/scanner" > "$OUT/scanner.txt"
python3 tests/scanner/check_scanner.py < "$OUT/scanner.txt"

echo "== credentials"
$SWIFTC $F/Band/KeyStore.swift $F/Band/MiProtocol.swift $F/Band/MiBind.swift Sources/MacCredentials.swift \
    tests/credentials/main.swift -o "$OUT/credentials"
"$OUT/credentials"

echo "== history"
$SWIFTC ../ios/tests/ingest/store/stub.swift $F/Band/ActivityFiles.swift $F/Analytics/*.swift $F/Data/*.swift \
    Sources/MacHistory.swift Sources/MacHistorySnapshot.swift Sources/MacHistoryExport.swift \
    tests/history/main.swift -o "$OUT/history"
"$OUT/history" ../ios/tests/activity/fixtures

echo "== Xiaomi pairing (synthetic)"
$SWIFTC -parse-as-library $F/Band/*.swift $F/Data/*.swift $F/Analytics/*.swift tests/xiaomi/main.swift -o "$OUT/xiaomi"
python3 tests/xiaomi/reference.py > "$OUT/form"
"$OUT/xiaomi" "$OUT/form"

echo "== pixel faces"
sh tests/faces/run.sh

echo "== watch face transfer"
$SWIFTC $F/Band/MiProtocol.swift $F/Band/MiWatchFace.swift tests/face-transfer/main.swift -o "$OUT/transfer"
python3 tests/face-transfer/reference.py > "$OUT/vectors"
"$OUT/transfer" "$OUT/vectors"

echo "== link"
sh ../band/byteblock/build.sh "$OUT/Minutape"
$SWIFTC $F/Band/*.swift $F/Data/*.swift $F/Analytics/*.swift tests/link/main.swift -o "$OUT/link"
"$OUT/link" "$OUT/Minutape/MinutapeSetup.face"

echo "== app"
$SWIFTC $F/Band/*.swift $F/Data/*.swift $F/Analytics/*.swift Sources/MacCredentials.swift Sources/MacAppLogic.swift \
    tests/app/main.swift -o "$OUT/app"
"$OUT/app"

echo "== bundle"
sh build.sh
