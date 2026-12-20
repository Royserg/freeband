#!/bin/sh
set -eu
cd "$(dirname "$0")"
out=../../out/byteblock
sh build.sh "$out"
luajit test_installer.lua "$out"
cc="clang -Wall -Wextra -Werror -std=c11 -I$out"
$cc -O2 test.c -o "$out/test"
"$out/test"
$cc -fobjc-arc -framework AppKit preview.m -o "$out/preview"
"$out/preview" "$out"
