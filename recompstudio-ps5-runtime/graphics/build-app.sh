#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds the graphics test as an app for a jailbroken PS5, from the driver made by build-driver.sh. Runs inside Linux.
# The app is fake-signed: only a console that was opened for homebrew accepts it. Nothing is sent to a console.
# The converter and the small module libc.prx are built from the source in PS5_Vulkan (GPL-3.0-or-later).
# usage: build-app.sh <PS5_Mesa source> <PS5_Vulkan source> <work folder of build-driver.sh> <output folder>
set -e
HERE=$(cd "$(dirname "$0")" && pwd); SOURCE=$1; VULKAN=$2; WORK=$3; OUT=$4
TOOLS=${PS5_PAYLOAD_SDK:?Set PS5_PAYLOAD_SDK to the folder of ps5-payload-sdk}; LIB=$TOOLS/target/lib; NATIVE=$VULKAN/tooling/native
T=$WORK/app; mkdir -p "$T"; [ -f "$WORK/test/libradv.a" ] || { echo "Run build-test.sh first"; exit 1; }
if [ ! -f "$T/libc.prx" ]; then
  clang++-20 -std=c++20 -O2 "$NATIVE/libc_builder.cpp" -o "$T/libc-builder"
  clang++-20 -std=c++20 -O2 "$NATIVE/native_app_builder.cpp" "$NATIVE/self_container.cpp" "$NATIVE/elf_object.cpp" "$NATIVE/sce_module_writer.cpp" -lz -o "$T/tool"
  "$T/libc-builder" "$NATIVE/runtime/api-surface.txt" "$NATIVE/runtime/imports.txt" "$T/libc.elf"
  "$T/tool" self --sign --in "$T/libc.elf" --out "$T/libc.prx"
fi
(cd "$T" && sha256sum --check --quiet "$VULKAN/runtime/libc.prx.sha256")
ID=$(cat "$HERE"/test/* "$HERE"/src/*.c "$HERE"/app/* "$0" "$WORK/test/libradv.a" | sha256sum | cut -c1-8)
FLAGS="-O2 -g1 -march=znver2 -faligned-new=16 -I$HERE/include -Wall -Wextra"
CXXFLAGS="$FLAGS -std=c++20 -Wno-missing-field-initializers -I$WORK/test -I$SOURCE/include"
"$TOOLS/bin/prospero-clang++" $CXXFLAGS -DINSTALLED_APP -DBUILD_ID="\"$ID\"" -DMESA_ID="\"$(cut -c1-12 "$SOURCE/.revision")\"" -c "$HERE/test/main.cpp" -o "$T/main.o"
"$TOOLS/bin/prospero-clang++" $CXXFLAGS -c "$HERE/../rexglue/src/thread_variables_ps5.cpp" -o "$T/thread_variables.o"
"$TOOLS/bin/prospero-clang++" -std=c++20 -O2 -c "$NATIVE/app_crt.cpp" -o "$T/app_crt.o"
for name in app_ps5 system_ps5 folders_ps5 threads_ps5; do "$TOOLS/bin/prospero-clang" $FLAGS -fno-builtin -c "$HERE/src/$name.c" -o "$T/$name.o"; done
# From the toolkit's libc only what makes no system calls.
rm -rf "$T/libc"; mkdir "$T/libc"; (cd "$T/libc" && ar x "$LIB/libc.a" regcomp.o regexec.o regfree.o qsort_r.o localtime.o)
WRAP=""; for name in malloc calloc realloc free posix_memalign aligned_alloc opendir readdir closedir pthread_create pthread_join pthread_detach; do WRAP="$WRAP --wrap=$name"; done
"$TOOLS/bin/prospero-lld" -T "$HERE/app/app.ld" -L "$VULKAN/tooling/psbc" -L "$NATIVE" --eh-frame-hdr -e _start --no-dependent-libraries --no-dynamic-linker $WRAP \
  --version-script "$NATIVE/app-symbols.map" --exclude-libs=ALL -o "$T/$ID.elf" "$T/app_crt.o" "$T/main.o" "$T/thread_variables.o" "$T/app_ps5.o" "$T/system_ps5.o" "$T/folders_ps5.o" "$T/threads_ps5.o" "$T"/libc/*.o \
  --whole-archive "$WORK/test/libradv.a" --no-whole-archive --start-group "$LIB/libc++.a" "$LIB/libc++abi.a" "$LIB/libunwind.a" --end-group \
  --as-needed "$LIB/libkernel.so" "$LIB/libSceLibcInternal.so" "$LIB/libSceAgc.so" "$LIB/libSceAgcDriver.so" "$LIB/libSceVideoOut.so" "$LIB/libSceSystemService.so"
sh "$HERE/pack-app.sh" "$T" "$VULKAN" "$T/$ID.elf" "$HERE/app/param.json" "$OUT/PPSA99871"
echo "RecompForge graphics app $ID"
