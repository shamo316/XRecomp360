#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds the graphics test for a jailbroken PS5 from the driver made by build-driver.sh. Runs inside Linux. It signs nothing
# and sends nothing to a console.
# usage: build-test.sh <PS5_Mesa source> <work folder of build-driver.sh> <output folder>
set -e
HERE=$(cd "$(dirname "$0")" && pwd); SOURCE=$1; WORK=$2; OUT=$3
TOOLS=${PS5_PAYLOAD_SDK:?Set PS5_PAYLOAD_SDK to the folder of ps5-payload-sdk}
T=$WORK/test; mkdir -p "$T"
for kind in vert frag; do
  glslangValidator --target-env vulkan1.3 --vn triangle_$kind -o "$T/triangle_$kind.h" "$HERE/test/triangle.$kind" > /dev/null
done
BUILT=$WORK/driver/src/amd/vulkan/libvulkan_radeon.a; ARCHIVE=$T/libradv.a
# The driver has its own copy of the C11 thread functions, which the toolkit's libc also has.
for name in call_once cnd_broadcast cnd_destroy cnd_init cnd_signal cnd_timedwait cnd_wait mtx_destroy mtx_init mtx_lock mtx_timedlock \
    mtx_trylock mtx_unlock thrd_create thrd_current thrd_detach thrd_equal thrd_exit thrd_join thrd_sleep thrd_yield tss_create \
    tss_delete tss_get tss_set; do echo "$name mesa_$name"; done > "$T/names.txt"
[ "$ARCHIVE" -nt "$BUILT" ] || llvm-objcopy-20 --redefine-syms="$T/names.txt" "$BUILT" "$ARCHIVE"
ID=$(cat "$HERE"/test/* "$HERE"/src/*.c "$ARCHIVE" | sha256sum | cut -c1-8)
FLAGS="-O2 -g1 -march=znver2 -faligned-new=16"
CXXFLAGS="$FLAGS -std=c++20 -Wall -Wextra -Wno-missing-field-initializers -I$T -I$SOURCE/include"
"$TOOLS/bin/prospero-clang++" $CXXFLAGS -DBUILD_ID="\"$ID\"" -DMESA_ID="\"$(cut -c1-12 "$SOURCE/.revision")\"" -c "$HERE/test/main.cpp" -o "$T/main.o"
"$TOOLS/bin/prospero-clang++" $CXXFLAGS -c "$HERE/../rexglue/src/thread_variables_ps5.cpp" -o "$T/thread_variables.o"
OBJECTS="$T/main.o $T/thread_variables.o"
for file in "$HERE/src/system_ps5.c"; do
  "$TOOLS/bin/prospero-clang" $FLAGS -Wall -Wextra -c "$file" -o "$T/$(basename "$file" .c).o"; OBJECTS="$OBJECTS $T/$(basename "$file" .c).o"
done
# The driver finds its own functions through weak names, so it is linked whole.
"$TOOLS/bin/prospero-clang++" -o "$T/$ID.elf" $OBJECTS -Wl,-T,"$HERE/../rexglue/app/ps5.x" -Wl,--whole-archive "$ARCHIVE" -Wl,--no-whole-archive \
  -lSceAgc -lSceAgcDriver -lSceVideoOut -lSceSystemService
APP="$OUT/RecompForgeGraphics"; rm -rf "$APP"; mkdir -p "$APP/sce_sys"
"$TOOLS/bin/prospero-strip" --strip-debug -o "$APP/eboot.elf" "$T/$ID.elf"
cp "$HERE/../selftest/icon0.png" "$APP/sce_sys/icon0.png"
nm -D --undefined-only "$APP/eboot.elf" | awk '{print $NF}' | sort -u > "$T/imports.txt"
for lib in $(readelf -d "$APP/eboot.elf" | sed -n 's/.*NEEDED.*\[\(.*\)\]/\1/p'); do
  nm -D --defined-only "$TOOLS/target/lib/$(echo "$lib" | sed 's/\.sprx$/.so/')" | awk '{print $NF}'
done | sort -u > "$T/stubs.txt"
missing=$(comm -23 "$T/imports.txt" "$T/stubs.txt")
[ -z "$missing" ] || { echo "Not in any stub: $missing"; exit 1; }
echo "RecompForgeGraphics $ID: $(wc -l < "$T/imports.txt") imported names, all found"
