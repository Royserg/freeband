#!/bin/sh
# Build the fixed Global 3.201.026 module and its iPhone setup package.
set -eu
out=$1
mkdir -p "$out"
out=$(cd "$out" && pwd)
cd "$(dirname "$0")"
unset SDKROOT IPHONEOS_DEPLOYMENT_TARGET TOOLCHAINS
export TMPDIR="$out/"
export CLANG_MODULE_CACHE_PATH="$out/modules"
faces=../../ios/Freeband/Band
xcrun --sdk macosx swiftc -swift-version 5 -module-cache-path "$out/modules" \
    "$faces/PixelFace.swift" "$faces/PixelFaceCanvas.swift" "$faces/PixelFaceScenes.swift" \
    Art.swift -o "$out/art"
cp LICENSE.miwatch "$out/"
"$out/art" "$out" > "$out/art.h"
set --
if command -v arm-none-eabi-gcc >/dev/null; then
    arm-none-eabi-gcc -std=c11 -Wall -Wextra -Werror -mcpu=cortex-m33 -mthumb \
        -mfloat-abi=hard -mfpu=fpv5-sp-d16 -ffreestanding -fno-common -fno-builtin \
        -fno-stack-protector -fno-jump-tables -fno-unwind-tables -fno-asynchronous-unwind-tables \
        -fdata-sections -fno-function-sections -Os -nostdlib -I"$out" -c application.c -o "$out/Minutape.o"
    arm-none-eabi-gcc -mcpu=cortex-m33 -mthumb -mfloat-abi=hard -mfpu=fpv5-sp-d16 \
        -nostdlib -r -T launcher.ld "$out/Minutape.o" -o "$out/Minutape-linked.o"
else
    set -- --clang
    xcrun --sdk macosx clang -Wall -Wextra -Werror -std=c11 -I"$out" -target arm-none-eabi \
        -mcpu=cortex-m33 -mthumb -mfloat-abi=hard -mfpu=fpv5-sp-d16 \
        -ffreestanding -fno-common -fno-builtin -fno-stack-protector -fno-jump-tables \
        -fno-unwind-tables -fno-asynchronous-unwind-tables -mno-movt -Os \
        -c application.c -o "$out/Minutape-linked.o"
fi
python3 -IB module.py "$out/Minutape-linked.o" "$out/Minutape-M2552B1-3.201.026.elf"
"$out/art" "$out" installer.lua "$@"
