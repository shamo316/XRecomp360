#!/bin/bash
# Builds ReXGlue's tool and xexinfo from the source that the PS5 build uses too. The source stays as it is.
# usage: build.sh <source of ReXGlue> <SDKData> <output folder> [-j<n>]
set -eo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); SOURCE=$1; DATA=$2; OUT=$3; WORK=/root/host-tools; VERSION=$(basename "$SOURCE" | sed 's/^sdk-//')
rm -rf "$WORK/src"; mkdir -p "$WORK"; cp -a "$SOURCE" "$WORK/src"
# The repairs of the Mac package. They change how code is translated, so both apps must have the same.
patch -s -p1 -d "$WORK/src" < "$DATA/sdk-patches/$VERSION-mac.patch"
C=clang-20; CXX=clang++-20
[ -z "$ARM_CLANG" ] || { C="$ARM_CLANG/clang --target=x86_64-linux-gnu"; CXX="$ARM_CLANG/clang++ --target=x86_64-linux-gnu"; }  # only for tests on a Mac
CC=$C CXX=$CXX cmake -G Ninja -S "$HERE" -B "$WORK/build" -DCMAKE_BUILD_TYPE=Release -DREXSDK_DIR="$WORK/src" -DXEXINFO_DIR="$DATA/xexinfo" -DCMAKE_C_FLAGS=-march=x86-64-v2 -DCMAKE_CXX_FLAGS=-march=x86-64-v2 > "$WORK/configure.log" 2>&1 || { tail -30 "$WORK/configure.log"; exit 1; }
ninja -C "$WORK/build" $4 rexglue xexinfo rexfilesystem
sh "$HERE/collect.sh" "$OUT.new" "$WORK/build" "$WORK/src/out"
rm -rf "$OUT"; mv "$OUT.new" "$OUT"; rm -rf "$WORK"
