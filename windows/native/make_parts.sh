#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Collects what is the same for every game from a finished build in Linux, so that build_ps5.py needs neither Linux nor these sources:
# the toolkit's headers and libraries, ReXGlue, the graphics driver, and the files that end up in each app.
# Runs in the Linux machine after build-game.sh made any game. It holds nothing of that game.
# usage: make_parts.sh <output folder>, with the folders of ../../xrecomp360-ps5-runtime/rexglue/build-game.sh
set -e
OUT=$1; SDK=${PS5_PAYLOAD_SDK:-/root/ps5sdk}; WORK=${WORK:-/root/ps5game}; DRIVER=${DRIVER:-/root/radv/work}; VULKAN=${VULKAN:-/root/radv/vulkan}; RUNTIME=${RUNTIME:-/root/ps5-game}
[ -f "$WORK/build/whole.txt" ] && [ -f "$DRIVER/app/libc.prx" ] || { echo "Build a game first"; exit 1; }
rm -rf "$OUT"; mkdir -p "$OUT/toolkit/target/lib" "$OUT/include" "$OUT/lib" "$OUT/objects" "$OUT/link" "$OUT/app" "$OUT/console" "$OUT/tools"
cp -RL "$SDK/target/include" "$OUT/toolkit/target/"
for name in libc++.a libc++experimental.a libc++abi.a libunwind.a libkernel.so libSceLibcInternal.so libSceAgc.so libSceAgcDriver.so libSceVideoOut.so libSceSystemService.so libSceAudioOut.so libScePad.so libSceUserService.so; do cp "$SDK/target/lib/$name" "$OUT/toolkit/target/lib/"; done
headers() { mkdir -p "$2"; (cd "$1" && find . -type f \( -name '*.h' -o -name '*.hpp' -o -name '*.inc' -o -name '*.inl' -o -name '*.ipp' \) | tar cf - -T -) | tar xf - -C "$2"; }
headers "$WORK/sdk/src" "$OUT/include/src"; headers "$WORK/sdk/include" "$OUT/include/rex"; headers "$WORK/build/sdk/include" "$OUT/include/made"
headers "$WORK/sdk/thirdparty/imgui" "$OUT/include/imgui"; headers "$WORK/sdk/thirdparty/simde/simde" "$OUT/include/simde/simde"
cp "$WORK/sdk/src/base/thread_variables_ps5.cpp" "$WORK/sdk/src/base/remove_folder_ps5.cpp" "$OUT/app/"
cp "$WORK"/sdk/out/linux-amd64/*.a "$DRIVER/test/libradv.a" "$OUT/lib/"
# The program is linked with these whole, in this order. The first line is the game's own code.
sed 1d "$WORK/build/whole.txt" | sed 's|.*/||' > "$OUT/lib/whole.txt"; echo libradv.a >> "$OUT/lib/whole.txt"
cp "$DRIVER/app/app_crt.o" "$WORK/app_ps5.o" "$WORK/system_ps5.o" "$WORK/folders_ps5.o" "$WORK/threads_ps5.o" "$WORK/update_start.o" "$OUT/objects/"
"$SDK/bin/prospero-clang" -O2 -g1 -march=znver2 -Wall -Wextra -fPIC -fno-stack-protector -c "$RUNTIME/rexglue/app/update_module.c" -o "$OUT/objects/update_module.o"  # as build-updates.sh does
# The effects on the finished picture are the same for every game, so they are compiled once, in Linux. build_ps5.py links them in the order of app/CMakeLists.txt.
for name in picture_effects ps5_compute_fx mihawkgen/src/fg_common mihawkgen/src/fg_neural mihawkgen/src/fg_splat mihawkgen/src/fg_vulkan mihawkgen/model; do
  made=$(find "$WORK/build/CMakeFiles/eboot.dir" -path "*/rexglue/effects/$name.cpp.o"); [ -f "$made" ] || { echo "The build has no $name.cpp.o"; exit 1; }
  cp "$made" "$OUT/objects/effect_$(basename "$name").o"; echo "effect_$(basename "$name").o"
done > "$OUT/objects/effects.txt"
for file in "$WORK"/libc/*.o; do cp "$file" "$OUT/objects/libc_$(basename "$file")"; done
cp "$WORK/libSceSaveData_native.so" "$OUT/toolkit/target/lib/"
A=$RUNTIME/rexglue/app; cp "$A"/*.ld "$A"/*.x "$A/symbols.map" "$A/update.map" "$OUT/link/"
for folder in psbc native; do find "$VULKAN/tooling/$folder" -maxdepth 1 -name '*.ld' -exec cp {} "$OUT/link/" \; 2>/dev/null || true; done
cp "$A"/*.h "$A"/*.cpp "$A/build_number.c" "$OUT/app/"; rm -f "$OUT/app/main.cpp" "$OUT/app/saves_main.cpp"
mkdir "$OUT/include/src/effects"; cp "$RUNTIME"/rexglue/effects/*.h "$OUT/include/src/effects/"  # game_main.cpp and others name them as effects/...
cp "$DRIVER/app/libc.prx" "$RUNTIME/selftest/icon0.png" "$A/param.json" "$OUT/console/"
cp "$RUNTIME/rexglue/tools/place_names.py" "$RUNTIME/rexglue/tools/imports.py" "$RUNTIME/rexglue/tools/make_update_info.py" "$OUT/tools/"
(cd "$RUNTIME/rexglue" && sha256sum app/* rexglue-*.patch $(find effects -type f)) > "$OUT/runtime.sha256"  # package.sh refuses parts of an older runtime
# The compiler's options come from the real build, so they cannot become different ones. Folders are added by build_ps5.py.
ninja -C "$WORK/build" -t commands eboot | grep -- '-c [^ ]*/game_main.cpp$' | python3 -I -c '
import json, shlex, sys
words, keep = shlex.split(sys.stdin.read())[1:], []
for word in words[:words.index("-MD")]:
    if word.startswith(("-I", "--sysroot=")) or word.split("=")[0] in ("-DBUILD_ID", "-DGAME_INIT_HEADER", "-DGAME_NAME", "-DAPP_ID"):
        continue
    if not word.startswith("-") or "/root" in word.replace("-DIMGUI_USER_CONFIG", ""):
        sys.exit("Unknown option: " + word)
    keep.append(word)
if "-DUPDATE_FOLDER=\"/data/xrecomp360/updates\"" not in keep:
    sys.exit("The folder for small updates is another one than in gameupdates.py")
json.dump(keep, open(sys.argv[1], "w"), indent=1)' "$OUT/options.json"
(cd "$OUT" && find . -type f ! -name version | sort | xargs sha256sum | sha256sum | cut -c1-16) > "$OUT/version"
echo "Ready: $OUT, $(du -sm "$OUT" | cut -f1) MB, version $(cat "$OUT/version")"
