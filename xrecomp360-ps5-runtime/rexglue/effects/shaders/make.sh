#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Compiles the shaders of this folder into ../effect_spirv.inc and ../ps5_compute_fx_spirv.inc. It needs glslangValidator of the Vulkan SDK.
# Those of MihawkGen have a script of their own: ../mihawkgen/compile-shaders.sh
set -e
cd "$(dirname "$0")"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
one() { # <name in the file> <target> <source> <more>...
  name=$1 target=$2 source=$3; shift 3
  "${GLSLANG:-glslangValidator}" -V --target-env "$target" -g0 --quiet "$@" "$source" -o "$T/one.spv"
  echo "static constexpr uint32_t $name[] = {"
  od -An -v -tx4 "$T/one.spv" | sed -E 's/([0-9a-f]{8})/0x\1,/g; s/ +/ /g'
  echo "};"
}
first="// SPDX-License-Identifier: GPL-3.0-or-later
// Made by shaders/make.sh from the sources next to it. See NOTICE.txt."
echo "$first" > "$T/pictures"; echo "$first" > "$T/flow"
for name in copy.vert copy.frag smaa_edge.vert smaa_edge.frag smaa_weight.vert smaa_weight.frag smaa_blend.vert smaa_blend.frag fg0.frag fg1.frag fg2.frag fg3.frag fg4.frag fg5.frag fg6.frag fg7.frag; do
  one "k_$(echo "$name" | tr . _)" vulkan1.0 "$name" >> "$T/pictures"
done
pass=0
for name in PrepareLuma LumaPyramid ScdHistogram ScdDivergence Search Filter Scale LumaGain; do
  one "kSpirvOf$name" vulkan1.1 of_passes.comp -S comp -Ifidelityfx -DOF_PASS=$pass >> "$T/flow"; pass=$((pass + 1))
done
one kSpirvFgRefine vulkan1.1 fg_warp.comp -S comp -DFG_PASS=0 >> "$T/flow"
for format in 0:Rgba8 1:Rgba16f 2:Unformatted; do one "kSpirvFgComposite${format#*:}" vulkan1.1 fg_warp.comp -S comp -DFG_PASS=1 -DOUT_FORMAT=${format%:*} >> "$T/flow"; done
one kSpirvFgCamera vulkan1.1 fg_warp.comp -S comp -DFG_PASS=2 >> "$T/flow"
one kSpirvFgVerdict vulkan1.1 fg_warp.comp -S comp -DFG_PASS=3 >> "$T/flow"
mv "$T/pictures" ../effect_spirv.inc; mv "$T/flow" ../ps5_compute_fx_spirv.inc
