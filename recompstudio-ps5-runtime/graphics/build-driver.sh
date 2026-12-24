#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds the Vulkan driver of PS5_Mesa (RADV, MIT) as one static library with ps5-payload-sdk. Runs inside Linux.
# The steps follow tools/build-radv.sh of PS5_Vulkan (GPL-3.0-or-later). The shader cache is left out for now.
# usage: build-driver.sh <PS5_Mesa source> <work folder>
set -e
HERE=$(cd "$(dirname "$0")" && pwd); SOURCE=$1; WORK=$2; MESON=${MESON:-meson}
TOOLS=${PS5_PAYLOAD_SDK:?Set PS5_PAYLOAD_SDK to the folder of ps5-payload-sdk}
mkdir -p "$WORK/bin"; export PATH="/usr/lib/llvm-20/bin:$PATH"
# Two tools that run on Linux and turn Mesa's own OpenCL code into shaders.
if [ ! -f "$WORK/tools/build.ninja" ]; then
  CC=clang-20 CXX=clang++-20 $MESON setup "$WORK/tools" "$SOURCE" -Dbuildtype=release -Dmesa-clc=enabled -Dinstall-mesa-clc=true \
    -Dgallium-drivers= -Dvulkan-drivers= -Dplatforms= -Dglx=disabled -Degl=disabled -Dgbm=disabled -Dopengl=false -Dgles1=disabled \
    -Dgles2=disabled -Dllvm=enabled -Dshared-llvm=enabled -Dbuild-tests=false -Dvalgrind=disabled -Dlibunwind=disabled -Dzstd=disabled \
    -Dxmlconfig=disabled -Dtools=
fi
ninja -C "$WORK/tools" src/compiler/clc/mesa_clc src/compiler/spirv/vtn_bindgen2
ln -sf "$WORK/tools/src/compiler/clc/mesa_clc" "$WORK/tools/src/compiler/spirv/vtn_bindgen2" "$WORK/bin/"; export PATH="$WORK/bin:$PATH"
cat > "$WORK/ps5.ini" <<I
[binaries]
c = '$TOOLS/bin/prospero-clang'
cpp = '$TOOLS/bin/prospero-clang++'
ar = '$TOOLS/bin/prospero-ar'
strip = '$TOOLS/bin/prospero-strip'
pkg-config = '$TOOLS/bin/prospero-pkg-config'
[host_machine]
system = 'freebsd'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
[built-in options]
default_library = 'static'
c_args = ['-I$HERE/include', '-march=znver2']
cpp_args = ['-I$HERE/include', '-march=znver2', '-faligned-new=16']
[properties]
needs_exe_wrapper = true
I
if [ ! -f "$WORK/driver/build.ninja" ]; then
  $MESON setup "$WORK/driver" "$SOURCE" --cross-file "$WORK/ps5.ini" -Dvulkan-drivers=amd -Dgallium-drivers= -Dplatforms= -Dradv-winsys=ps5 \
    -Dllvm=disabled -Damd-use-llvm=false -Dvideo-codecs= -Dbuildtype=release -Db_ndebug=true -Dglx=disabled -Degl=disabled -Dgbm=disabled \
    -Dopengl=false -Dgles1=disabled -Dgles2=disabled -Dvalgrind=disabled -Dlibunwind=disabled -Dzstd=disabled -Dzlib=disabled \
    -Dexpat=disabled -Dxmlconfig=disabled -Dshader-cache=disabled -Dbuild-tests=false -Dvulkan-layers= -Dtools= -Dmesa-clc=system \
    -Dradv-build-id="$(cat "$SOURCE/.revision")"
fi
ninja -C "$WORK/driver" $NINJA_EXTRA src/amd/vulkan/libvulkan_radeon.a
ls -l "$WORK/driver/src/amd/vulkan/libvulkan_radeon.a"
