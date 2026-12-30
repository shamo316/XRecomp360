# SPDX-License-Identifier: GPL-3.0-or-later
# Part of build.sh, which has linked the installed program: links the same program as a module for each number in UPDATES, converts and signs it.
# The converter that the graphics driver brings along can only make programs. MODULE_TOOL is a newer one, which ../../XRecomp360/SDKData/ps5-setup/linux.sh builds.
STUBS=$WORK/stubs; rm -rf "$STUBS"; mkdir -p "$STUBS" "$OUT/updates"
for name in libkernel libSceLibcInternal libSceAgc libSceAgcDriver libSceVideoOut libSceSystemService libSceAudioOut libScePad libSceUserService; do cp "$LIB/$name.so" "$STUBS/"; done
cp "$STUB.so" "$STUBS/"
for name in $STUBS/*.so; do "$TOOLS/bin/llvm-nm" -D --defined-only "$name" | awk '{print $NF}'; done | sort -u > "$WORK/known-names"
compile -fPIC -fno-stack-protector -c "$HERE/app/update_module.c" -o "$WORK/update_module.o"
for build in $UPDATES; do
  number "$build"; M=$WORK/update-$build
  LINKED=$M.shared
  connect_with_table --shared -Bsymbolic --no-undefined --version-script "$HERE/app/update.map" -soname update.prx -o "$M.shared" "$WORK/update_module.o" "$WORK/build_number_$build.o"
  "$TOOLS/bin/llvm-nm" -D --undefined-only "$M.shared" | awk '{print $NF}' | sort -u > "$WORK/used-names"
  MISSING=$(comm -23 "$WORK/used-names" "$WORK/known-names"); [ -z "$MISSING" ] || { echo "No library of the console has:" $MISSING; exit 1; }
  [ "$(grep -c '^.quad' "$WORK/imports.S")" = "$(wc -l < "$WORK/used-names")" ] || { echo "The update's table of functions is not complete"; exit 1; }
  if objdump -d --no-show-raw-insn "$M.shared" | grep -qw syscall; then echo "The update makes a system call of its own"; exit 1; fi
  "$MODULE_TOOL" link --module --in "$M.shared" --out "$M.converted" --stub-dir "$STUBS" --module-sdk 0x02000009 --companion-sdk 0x08050001 --file-name update.prx
  LC_ALL=C sed -i 's/libSceSaveData_native\.\(s\{0,1\}prx\)/libSceSaveData.native.\1/g' "$M.converted"
  "$MODULE_TOOL" self --sign --in "$M.converted" --out "$OUT/updates/update-$build.prx"
  "$TOOLS/bin/llvm-nm" -n -C --defined-only "$M.shared" | python3 -I "$HERE/tools/place_names.py" "$OUT/updates/names-$build.bin"
  echo "Update $build: $(wc -l < "$WORK/used-names") functions of the console, $(stat -c %s "$OUT/updates/update-$build.prx") bytes"
  "$TOOLS/bin/llvm-objcopy" --only-keep-debug "$M.shared" "$WORK/symbols/$ID-update-$build.elf"; rm "$M.shared" "$M.converted"  # to look up a crash
done
