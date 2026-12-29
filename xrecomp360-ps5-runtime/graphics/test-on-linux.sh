#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Runs the graphics test on x86-64 Linux with two drivers built from the same PS5_Mesa source: a software renderer, which
# really draws, and the PS5 driver with its model of the console, which compiles shaders but draws nothing.
# usage: test-on-linux.sh <PS5_Mesa source> <work folder of build-driver.sh>
set -e
HERE=$(cd "$(dirname "$0")" && pwd); SOURCE=$1; WORK=$2; MESON=${MESON:-meson}
export PATH="$WORK/bin:/usr/lib/llvm-20/bin:$PATH" CC=clang-20 CXX=clang++-20
OFF="-Dplatforms= -Dglx=disabled -Degl=disabled -Dgbm=disabled -Dopengl=false -Dgles1=disabled -Dgles2=disabled -Dvideo-codecs= -Dvalgrind=disabled
  -Dlibunwind=disabled -Dzstd=disabled -Dexpat=disabled -Dxmlconfig=disabled -Dshader-cache=disabled -Dbuild-tests=false -Dvulkan-layers= -Dtools= -Dmesa-clc=system"
[ -f "$WORK/software/build.ninja" ] || $MESON setup "$WORK/software" "$SOURCE" $OFF -Dbuildtype=release -Dvulkan-drivers=swrast -Dgallium-drivers=llvmpipe -Dllvm=enabled -Dshared-llvm=enabled
# One file of the model needs a header that newer Linux headers no longer bring. A copy is changed; sed breaks its hard link.
[ -d "$WORK/model-source" ] || { cp -rl "$SOURCE" "$WORK/model-source"; sed -i '1i #include <linux/types.h>' "$WORK/model-source/src/amd/common/ac_surface.c"; }
[ -f "$WORK/model/build.ninja" ] || $MESON setup "$WORK/model" "$WORK/model-source" $OFF -Dbuildtype=debugoptimized -Dvulkan-drivers=amd -Dgallium-drivers= -Dradv-winsys=ps5 -Dllvm=disabled -Damd-use-llvm=false
ninja -C "$WORK/software" src/gallium/targets/lavapipe/libvulkan_lvp.so; ninja -C "$WORK/model" src/amd/vulkan/libvulkan_radeon.so
T=$WORK/test
$CXX -std=c++20 -g -O1 -fsanitize=undefined -Wall -Wextra -Wno-missing-field-initializers -I"$T" -I"$SOURCE/include" -DBUILD_ID='"linux"' -DMESA_ID='"linux"' -c "$HERE/test/main.cpp" -o "$T/linux.o"
clang-20 -g -O1 -Wall -Wextra -I"$HERE/include" -c "$HERE/src/app_ps5.c" -o "$T/heap.o"
$CXX -std=c++20 -g -O1 -Wall -Wextra "$HERE/test/heap_test.cpp" "$T/heap.o" -o "$T/heap_test" -lpthread; "$T/heap_test"
clang-20 -g -O1 -Wall -Wextra -c "$HERE/src/threads_ps5.c" -o "$T/threads.o"
$CXX -std=c++20 -g -O1 -Wall -Wextra "$HERE/test/threads_test.cpp" "$T/threads.o" -Wl,--wrap=pthread_create,--wrap=pthread_join,--wrap=pthread_detach -static-libstdc++ -o "$T/threads_test" -lpthread; "$T/threads_test"
clang-20 -g -O1 -fsanitize=undefined,address -Wall -Wextra -c "$HERE/src/folders_ps5.c" -o "$T/folders.o"
$CXX -std=c++20 -g -O1 -fsanitize=undefined,address "$HERE/test/folders_test.cpp" "$T/folders.o" -o "$T/folders_test"; "$T/folders_test"
for driver in software/src/gallium/targets/lavapipe/libvulkan_lvp.so model/src/amd/vulkan/libvulkan_radeon.so; do
  $CXX -fsanitize=undefined -o "$T/linux" "$T/linux.o" "$WORK/$driver" -Wl,-rpath,"$(dirname "$WORK/$driver")" -lpthread
  case $driver in model*) export HAS_SCREEN=1; echo "The checks of drawn memory must fail here:";; esac
  echo "=== $driver"; "$T/linux" || echo "exit code $?"
done
