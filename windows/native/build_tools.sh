#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Makes the Windows programs that come with the app: ReXGlue's tool with this project's repairs, xexinfo, and the PS5 file converter of PS5_Vulkan.
# Runs on a Mac or Linux with CMake, Ninja and llvm-mingw 20261215.
# usage: build_tools.sh <folder of llvm-mingw> <source of ReXGlue> <tooling/native of PS5_Vulkan> <that of ps5-native-app-boilerplate> <work folder> <output folder>
set -e
HERE=$(cd "$(dirname "$0")" && pwd); REPO=$(cd "$HERE/../.." && pwd); MINGW=$(cd "$1" && pwd); SOURCE=$(cd "$2" && pwd); NATIVE=$(cd "$3" && pwd); MODULE=$(cd "$4" && pwd); mkdir -p "$5" "$6"; WORK=$(cd "$5" && pwd); OUT=$(cd "$6" && pwd)
PATH=$MINGW/bin:$PATH; DATA=$REPO/XRecomp360/SDKData; VERSION=0.16.1; NAME=x86_64-w64-mingw32
rm -rf "$WORK/new"; cp -R "$SOURCE" "$WORK/new"; rm -rf "$WORK/new/out"
patch -s -p1 -d "$WORK/new" < "$DATA/sdk-patches/$VERSION-mac.patch"
sed -i.old 's/set(REXGLUE_GPU_D3D12 ON)/set(REXGLUE_GPU_D3D12 OFF)/' "$WORK/new/CMakeLists.txt"; rm "$WORK/new/CMakeLists.txt.old"  # its shaders need Microsoft's compiler, and the tool draws nothing
mkdir -p "$WORK/src"; python3 "$REPO/xrecomp360-ps5-runtime/rexglue/tools/sync.py" "$WORK/new" "$WORK/src"; rm -rf "$WORK/new"
# Without REX_HOST_ALLOC_SANITIZED each file of the program gets ReXGlue's own new and delete, but not libc++.dll, and memory goes from one to the other.
# The folders of the Mac must not get into the programs.
FLAGS="-march=x86-64-v2 -DREX_HOST_ALLOC_SANITIZED=1 -I$HERE/compat -include $HERE/compat/windows_compat.h -ffile-prefix-map=$WORK=. -ffile-prefix-map=$REPO=. -ffile-prefix-map=$MINGW=."
cmake -G Ninja -S "$HERE/../app/linux/host-tools" -B "$WORK/build" -DCMAKE_TOOLCHAIN_FILE="$HERE/mingw.cmake" -DCMAKE_BUILD_TYPE=Release -DREXSDK_DIR="$WORK/src" -DXEXINFO_DIR="$DATA/xexinfo" \
  -DCMAKE_C_FLAGS="$FLAGS" -DCMAKE_CXX_FLAGS="$FLAGS -fms-extensions -Wno-error=align-mismatch" > "$WORK/configure.log" 2>&1 || { tail -30 "$WORK/configure.log"; exit 1; }
nice ninja -C "$WORK/build" rexglue xexinfo > "$WORK/build.log" 2>&1 || { grep -A5 "error:" "$WORK/build.log" | head -30; exit 1; }
rm -f "$OUT"/*.exe "$OUT"/*.dll
cp "$WORK/build/xexinfo.exe" "$WORK"/src/out/win-amd64/rexglue.exe "$WORK"/src/out/win-amd64/rex*.dll "$MINGW/$NAME/bin/libc++.dll" "$MINGW/$NAME/bin/libunwind.dll" "$OUT/"
(cd "$HERE" && $NAME-windres utf8.rc -o "$WORK/utf8.o")
$NAME-clang++ -std=c++20 -O2 -static -I"$HERE/shim" -ffile-prefix-map="$NATIVE=." "$NATIVE/native_app_builder.cpp" "$NATIVE/self_container.cpp" "$NATIVE/elf_object.cpp" "$NATIVE/sce_module_writer.cpp" "$WORK/utf8.o" -o "$OUT/ps5-native-tool.exe"
# The newer converter, which can also make the module of a small update.
$NAME-clang++ -std=c++20 -O2 -static -I"$HERE/shim" -ffile-prefix-map="$MODULE=." $(for name in elf_object native_app_builder sce_module_writer self_container; do echo "$MODULE/$name.cpp"; done) "$WORK/utf8.o" -o "$OUT/ps5-update-tool.exe"
for file in "$OUT"/*.exe "$OUT"/*.dll; do $NAME-strip "$file"; ! strings -a "$file" | grep -qF "$HOME" || { echo "$file names a folder of this computer"; exit 1; }; done
echo "Ready: $OUT"; ls "$OUT"
