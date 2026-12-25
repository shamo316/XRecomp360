#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Joins the objects of one recompiled DLL into one object and hides the names that all recompiled files share, such as xstart, __savegprlr_14 or,
# for DLL files at the same address, sub_88010000. C++ names stay: they come from ReXGlue's headers, and the linker keeps one of each.
# CMakeLists.txt calls it. usage: hide-names.sh <ld.lld> <llvm-nm> <llvm-objcopy> <output> <name to keep>,<name to keep> <objects...>
set -e
LD=$1; NM=$2; OBJCOPY=$3; OUT=$4; KEEP=$5; shift 5
"$LD" -r -o "$OUT.all" "$@"
"$NM" --defined-only --extern-only --format=just-symbols "$OUT.all" > "$OUT.defined"
for name in $(echo "$KEEP" | tr , " "); do grep -qx "$name" "$OUT.defined" || { echo "The recompiled DLL lacks $name"; exit 1; }; done
grep -v '^_Z' "$OUT.defined" | grep -vxF "$(echo "$KEEP" | tr , '\n')" > "$OUT.names" || true
"$OBJCOPY" --localize-symbols="$OUT.names" "$OUT.all" "$OUT"
rm -f "$OUT.all" "$OUT.defined" "$OUT.names"
