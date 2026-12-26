#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Turns a linked program into the folder of an installed app: converts it, fake-signs it and adds libc.prx, param.json and the icon.
# Runs inside Linux, with the converter that build-app.sh built. Nothing is sent to a console.
# usage: pack-app.sh <app folder in the work folder of build-app.sh> <PS5_Vulkan source> <linked program> <param.json> <output folder of the app>
set -e
HERE=$(cd "$(dirname "$0")" && pwd); T=$1; VULKAN=$2; PROGRAM=$3; PARAM=$4; APP=$5
LIB=${PS5_PAYLOAD_SDK:?Set PS5_PAYLOAD_SDK to the folder of ps5-payload-sdk}/target/lib
(cd "$T" && sha256sum --check --quiet "$VULKAN/runtime/libc.prx.sha256")
STUBS=""; for name in libkernel libSceLibcInternal libSceAgc libSceAgcDriver libSceVideoOut libSceSystemService libSceAudioOut libScePad libSceUserService; do STUBS="$STUBS --stub $LIB/$name.so"; done
for stub in $MORE_STUBS; do STUBS="$STUBS --stub $stub"; done
rm -rf "$APP"; mkdir -p "$APP/sce_sys" "$APP/sce_module"
"$T/tool" link --in "$PROGRAM" --out "$PROGRAM.converted" $STUBS --module-sdk 0x02000009 --companion-sdk 0x08050001 --file-name eboot.elf
# The console's file is libSceSaveData.native.prx and the library in it libSceSaveData_native. The converter would shorten the second name.
LC_ALL=C sed -i 's/libSceSaveData_native\.\(s\{0,1\}prx\)/libSceSaveData.native.\1/g' "$PROGRAM.converted"
"$T/tool" self --sign --in "$PROGRAM.converted" --out "$APP/eboot.bin" --magic 0x1D3D154F
rm "$PROGRAM.converted"
cp "$T/libc.prx" "$APP/sce_module/"; cp "$PARAM" "$APP/sce_sys/param.json"; cp "$HERE/../selftest/icon0.png" "$APP/sce_sys/"
"$T/tool" self --inspect --file "$APP/eboot.bin"
# An app may only call the console's libraries. A system call of its own ends it.
nm -D --undefined-only "$PROGRAM" | awk '{print $NF}' | sort -u > "$T/imports.txt"
if objdump -d --no-show-raw-insn "$PROGRAM" | grep -qw syscall; then echo "The program makes a system call of its own"; exit 1; fi
echo "$(wc -l < "$T/imports.txt") imported names, no system calls"
