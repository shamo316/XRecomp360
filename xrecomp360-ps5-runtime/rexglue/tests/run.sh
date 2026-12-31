#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Runs the program on x86-64 Linux with the PS5 files for memory, fibers, files, text and thread variables. The PS5 files for signals, threads
# and the clock need the console. usage: run.sh <rexglue source of that version> <generated folder> <game name> <folder with default.xex> <work folder>
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd); SOURCE=$1; GENERATED=$2; GAME=$3; FILES=$4; WORK=$5
mkdir -p "$WORK"; rm -rf "$WORK/new"; mkdir "$WORK/new"
(cd "$SOURCE" && tar cf - --exclude=./out --exclude=./.git .) | tar xf - -C "$WORK/new"
for change in "$HERE"/rexglue-${REXGLUE_VERSION:-0.16.1}*.patch; do patch -s -p1 -d "$WORK/new" < "$change"; done
cp "$HERE"/src/* "$WORK/new/src/base/"
# The fiber file keeps a stack pointer instead of a ucontext_t.
sed -i '/^#elif REX_PLATFORM_LINUX || REX_PLATFORM_MAC$/{n;s/^#if REX_PLATFORM_PS5$/#if 1/}' "$WORK/new/include/rex/platform/thread.h"
grep -A1 '^#if 1$' "$WORK/new/include/rex/platform/thread.h" | grep -q stack_pointer_
# 16 KB pages, as on the console.
sed -i "s/^if (PS5)$/if (TRUE)/" "$WORK/new/cmake/rexglue_physical_offset.cmake"
# A view of the PS5's memory file never replaces what is there, so 0.16.1 must not keep the range for itself first.
sed -i 's/^#if REX_PLATFORM_LINUX && !REX_PLATFORM_PS5/#if 0/' "$WORK/new/src/kernel/memory.cpp"
python3 "$HERE/tools/sync.py" "$WORK/new" "$WORK/sdk"; rm -rf "$WORK/new"
clang++-20 -std=c++23 -O2 -Wall -Wextra -Werror -femulated-tls "$HERE/tests/thread_variables.cpp" "$HERE/src/thread_variables_ps5.cpp" -o "$WORK/tv" -lpthread
"$WORK/tv"
clang++-20 -std=c++23 -O2 -Wall -Wextra -Werror "$HERE/tests/remove_folder.cpp" "$HERE/src/remove_folder_ps5.cpp" -o "$WORK/rf"
clang++-20 -std=c++23 -O2 -Wall -Wextra -Werror "$HERE/tests/save_copies.cpp" "$HERE/tests/fake_save_data.cpp" "$HERE/app/save_copies.cpp" "$HERE/app/saved_data_place.cpp" -o "$WORK/sc" -lpthread
"$WORK/sc"
clang++-20 -std=c++23 -O2 -Wall -Wextra -Werror "$HERE/tests/game_name.cpp" -o "$WORK/gn"
"$WORK/gn"
clang++-20 -std=c++23 -O2 -Wall -Wextra -Werror "$HERE/tests/log_files.cpp" -o "$WORK/lf"
"$WORK/lf" "$WORK"
clang++-20 -std=c++23 -O2 -Wall -Wextra -Werror "$HERE/tests/shader_copies.cpp" -o "$WORK/shc"
"$WORK/shc"
clang++-20 -std=c++23 -O2 -Wall -Wextra -Werror "$HERE/tests/trigger_feel.cpp" -o "$WORK/tf"
clang++-20 -std=c++23 -O2 -Wall -Wextra -Werror -fsanitize=address,undefined "$HERE/tests/trigger_menu.cpp" -o "$WORK/tm"
"$WORK/tm" "$WORK/tm-files"
clang++-20 -std=c++23 -O2 -Wall -Wextra -Werror "$HERE/tests/rumble.cpp" -o "$WORK/ru"
"$WORK/ru"
"$WORK/tf"
"$WORK/rf"
cmake -S "$HERE/app" -B "$WORK/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang-20 -DCMAKE_CXX_COMPILER=clang++-20 \
  -DCMAKE_C_FLAGS= -DCMAKE_CXX_FLAGS= -DPS5_FILES_ON_LINUX=ON -DREXSDK_DIR="$WORK/sdk" -DGENERATED_DIR="$GENERATED" -DGAME_NAME="$GAME" -DBUILD_ID=linux -DMAIN="${MAIN:-main.cpp}" -DHOOKS="$HOOKS" \
  -DLD_LLD=ld.lld-20 -DLLVM_NM=llvm-nm-20 -DLLVM_OBJCOPY=llvm-objcopy-20
ninja -C "$WORK/build" eboot
rm -rf "$WORK/crashes"; mkdir "$WORK/crashes"
clang++-20 -std=c++23 -O2 -Wall -Wextra -Werror -msse4.1 -I"$WORK/sdk/src" -isystem "$WORK/sdk/include" -isystem "$WORK/build/sdk/include" -isystem "$WORK/sdk/thirdparty/simde" "$HERE/tests/crash_report.cpp" -o "$WORK/cr" -Wl,--start-group "$WORK"/sdk/out/linux-amd64/*.a -Wl,--end-group -lpthread -ldl
"$WORK/cr" "$WORK/crashes"
[ "$KEEP_SAVES" ] || rm -rf /tmp/recompforge  # with it, what an earlier run saved is still there
rm -rf "$WORK/run"; mkdir -p "$WORK/run"; cp "$WORK/build/eboot.elf" "$WORK/run/"
if [ "$MAIN" ]; then
  ln -s "$FILES" "$WORK/run/game"; for disc in "$(dirname "$FILES")"/disc[1-9] "$(dirname "$FILES")/addons"; do [ ! -d "$disc" ] || ln -s "$disc" "$WORK/run/"; done
else mkdir "$WORK/run/game"; cp "$FILES"/* "$WORK/run/game/"; fi
# The software renderer of Mesa draws. There is no screen, so the picture is only checked and not shown.
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json
clang-20 -shared -fPIC -O1 "$HERE/tests/retry_new_code.c" -o "$WORK/retry.so"
cd "$WORK/run"; LD_PRELOAD="$WORK/retry.so" timeout "${SECONDS_LIMIT:-200}" ./eboot.elf
