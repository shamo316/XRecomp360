#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds ReXGlue with the PS5 changes and one recompiled executable into a program for a jailbroken PS5.
# Runs inside Linux with ps5-payload-sdk, after ../graphics/build-app.sh, which leaves the driver and the converter in its work folder.
# The app is fake-signed: only a console that was opened for homebrew accepts it. Nothing is sent to a console.
# REXGLUE_VERSION picks the patches. usage: build.sh <rexglue source of that version> <generated folder> <game name> <folder with default.xex> <work folder> <output folder> <work folder of the driver> <PS5_Vulkan source>
set -e
# With UPDATES, a list of build numbers above BUILD_NUMBER, the same program is also linked as small updates (app/update.h), into <output folder>/updates.
# With ONLY_UPDATES as well, the installed program is not linked. They need the converter that the setup puts into /root/ps5-converter.
# For a game, set MAIN=game_main.cpp, HOOKS, APP_ID and APP_TITLE. The folder with default.xex may then be "none": the game's files are added later.
HERE=$(cd "$(dirname "$0")" && pwd); SOURCE=$1; GENERATED=$2; GAME=$3; FILES=$4; WORK=$5; OUT=$6; DRIVER=$7; VULKAN=$8
APP_ID=${APP_ID:-PPSA99872}; APP_TITLE=${APP_TITLE:-RecompForge picture test}
BUILD_NUMBER=${BUILD_NUMBER:-1}; TITLE_ID=${TITLE_ID:-0x4D5307E7}; GAME_CHECK=${GAME_CHECK:-0}; MAKER=${MAKER:-0}; UPDATE_FOLDER=${UPDATE_FOLDER:-/data/xrecomp360/updates}
MODULE_TOOL=${MODULE_TOOL:-/root/ps5-converter/module-tool}
[ -z "$UPDATES" ] || [ -x "$MODULE_TOOL" ] || { echo "The converter for small updates is not set up"; exit 1; }  # before the long part
TOOLS=${PS5_PAYLOAD_SDK:?Set PS5_PAYLOAD_SDK to the folder of ps5-payload-sdk}
VERSION=${REXGLUE_VERSION:-0.16.1}; mkdir -p "$WORK"
# The program is linked with every library in sdk/out, so none of another version of ReXGlue may be left there. Up to V0.4.5 no version was written down.
# The same goes for a change of the compiler, because Clang cannot load a header that another one compiled.
# The setup adds the same Clang for ARM. The toolkit's programs ask llvm-config where Clang is.
MADE=$VERSION; ARM=/usr/lib/llvm-20-arm64/bin; HOST_C=clang-20; HOST_CXX=clang++-20; COMPILERS=""
if [ -z "$INTEL_COMPILER" ] && "$ARM/clang" --version > /dev/null 2>&1; then
  export LLVM_CONFIG=$ARM/llvm-config; MADE="$VERSION arm64"; HOST_C="$ARM/clang --target=x86_64-linux-gnu"; HOST_CXX="$ARM/clang++ --target=x86_64-linux-gnu"
  # The toolkit's prospero-clang starts a dozen Intel programs for each file, which takes longer than most files. These start only Clang, with the same
  # options as prospero-clang for a file that is only compiled. Everything else still goes to prospero-clang.
  mkdir -p "$WORK/bin"
  for name in clang clang++; do
    if [ $name = clang ]; then SDK_DIR=$TOOLS; MORE="-isystem $TOOLS/target/include"; LANGUAGE=""; else SDK_DIR=$TOOLS/; MORE="-stdlib++-isystem $TOOLS/target/include/c++/v1"; LANGUAGE="-frtti -fexceptions"; fi
    cat > "$WORK/bin/$name" <<SCRIPT
#!/bin/sh
case " \$* " in *" -c "*) ;; *) exec $TOOLS/bin/prospero-$name "\$@" ;; esac
export SCE_PROSPERO_SDK_DIR=$SDK_DIR
exec $ARM/$name --start-no-unused-arguments -target x86_64-sie-ps5 -fvisibility-nodllstorageclass=default -isysroot $TOOLS $MORE \\
  -fno-stack-protector -fno-plt -femulated-tls $LANGUAGE --end-no-unused-arguments "\$@" --start-no-unused-arguments --sysroot $TOOLS --end-no-unused-arguments
SCRIPT
    chmod +x "$WORK/bin/$name"
  done
  COMPILERS="-DCMAKE_C_COMPILER=$WORK/bin/clang -DCMAKE_CXX_COMPILER=$WORK/bin/clang++"
fi
if [ "$(cat "$WORK/version" 2>/dev/null)" != "$MADE" ]; then rm -rf "$WORK/sdk" "$WORK/build"; echo "$MADE" > "$WORK/version"; fi
# The source is copied, so the original stays as it is. Only changed files are replaced, which keeps later builds short.
rm -rf "$WORK/new"; mkdir "$WORK/new"
(cd "$SOURCE" && tar cf - --exclude=./out --exclude=./.git .) | tar xf - -C "$WORK/new"
for change in "$HERE"/rexglue-$VERSION*.patch; do patch -s -p1 -d "$WORK/new" < "$change"; done
cp "$HERE"/src/* "$WORK/new/src/base/"
python3 "$HERE/tools/sync.py" "$WORK/new" "$WORK/sdk"; rm -rf "$WORK/new"
ID=$(cat "$HERE"/rexglue-$VERSION*.patch "$HERE"/src/* "$HERE"/app/* "$HERE"/effects/*.* "$HERE"/effects/mihawkgen/*/*.* "$HERE"/../graphics/src/*.c "$GENERATED"/../*/*.cpp $(echo "$HOOKS" | tr ";" " ") "$DRIVER/test/libradv.a" | sha256sum | cut -c1-8)
mkdir -p "$WORK/title"; APP_TITLE=$APP_TITLE LOG_TITLE=$LOG_TITLE APP_VERSION=${APP_VERSION:-unknown} APP_PLATFORM=${APP_PLATFORM:-Mac} python3 -I -c 'import json, os; [print("#define", name, json.dumps(os.environ[name], ensure_ascii=False)) for name in ("APP_TITLE", "LOG_TITLE", "APP_VERSION", "APP_PLATFORM")]' > "$WORK/title/new"
cmp -s "$WORK/title/new" "$WORK/title/app_title.h" || cp "$WORK/title/new" "$WORK/title/app_title.h"
# The PS5 target of Clang takes memory from new to be aligned to 32 bytes. ReXGlue's own operator new gives 16.
cmake -S "$HERE/app" -B "$WORK/build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_TOOLCHAIN_FILE="$TOOLS/toolchain/prospero.cmake" -DCMAKE_C_FLAGS="-march=znver2" -DCMAKE_CXX_FLAGS="-march=znver2 -fexperimental-library -faligned-new=16" \
  -DREXSDK_DIR="$WORK/sdk" -DGENERATED_DIR="$GENERATED" -DGAME_NAME="$GAME" -DAPP_ID="$APP_ID" -DTITLE_DIR="$WORK/title" -DBUILD_ID="$ID" -DMAIN="${MAIN:-main.cpp}" -DHOOKS="$HOOKS" -DUPDATE_FOLDER="$UPDATE_FOLDER" \
  -DLD_LLD="$TOOLS/bin/ld.lld" -DLLVM_NM="$TOOLS/bin/llvm-nm" -DLLVM_OBJCOPY="$TOOLS/bin/llvm-objcopy" $COMPILERS $CMAKE_EXTRA
# ReXGlue compiles its shaders with a program that it builds for this machine first.
CC=$HOST_C CXX=$HOST_CXX ninja -C "$WORK/build" $NINJA_EXTRA eboot
LIB=$TOOLS/target/lib; NATIVE=$VULKAN/tooling/native; T=$DRIVER/app; PROGRAM=$WORK/symbols/$ID.elf  # kept to look up a crash
mkdir -p "$WORK/symbols"
for name in app_ps5 system_ps5 folders_ps5 threads_ps5; do
  "$TOOLS/bin/prospero-clang" -O2 -g1 -march=znver2 -I"$HERE/../graphics/include" -Wall -Wextra -fno-builtin -c "$HERE/../graphics/src/$name.c" -o "$WORK/$name.o"
done
compile() { "$TOOLS/bin/prospero-clang" -O2 -g1 -march=znver2 -Wall -Wextra "$@"; }
number() { compile -DBUILD_NUMBER="$1" -DTITLE_ID="$TITLE_ID" -DGAME_CHECK="$GAME_CHECK" -DMAKER="$MAKER" -DAPP_ID="\"$APP_ID\"" -c "$HERE/app/build_number.c" -o "$WORK/build_number_$1.o"; }
compile -fno-stack-protector -DUPDATE_FOLDER="\"$UPDATE_FOLDER\"" -DMARK_FOLDER="\"/download0\"" $UPDATE_OPTIONS -c "$HERE/app/update_start.c" -o "$WORK/update_start.o"; number "$BUILD_NUMBER"
sh "$HERE/tests/update_symbols.sh" "$TOOLS/bin/llvm-nm" "$WORK/update_start.o"
# From the toolkit's libc only what makes no system calls.
rm -rf "$WORK/libc"; mkdir "$WORK/libc"; (cd "$WORK/libc" && ar x "$LIB/libc.a" regcomp.o regexec.o regfree.o qsort_r.o localtime.o gmtime.o no-locale.o)
WRAPPED="abort malloc calloc realloc free posix_memalign aligned_alloc opendir readdir closedir pthread_create pthread_join pthread_detach sceVideoOutOpen \
_ZNSt3__14__fs10filesystem12__remove_allERKNS1_4pathEPNS_10error_codeE"
WRAP=""; for name in $WRAPPED; do WRAP="$WRAP --wrap=$name"; done
# The toolkit has no stub for saved data. pack-app.sh gives the file its real name: the converter takes the library's name from the file's.
STUB=$WORK/libSceSaveData_native
"$TOOLS/bin/prospero-clang" -ffreestanding -fno-builtin -fPIC -fvisibility-nodllstorageclass=default -c "$HERE/app/save_data_stub.c" -o "$STUB.o"
"$TOOLS/bin/ld.lld" -m elf_x86_64 -shared -soname libSceSaveData_native.sprx -o "$STUB.so" "$STUB.o"
# The installed program and an update are the same program with another start.
connect() {
  "$TOOLS/bin/prospero-lld" -T "$HERE/app/app.ld" -L "$VULKAN/tooling/psbc" -L "$NATIVE" --eh-frame-hdr --no-relax --no-dependent-libraries $WRAP --exclude-libs=ALL "$@" \
    "$WORK/app_ps5.o" "$WORK/system_ps5.o" "$WORK/folders_ps5.o" "$WORK/threads_ps5.o" "$WORK"/libc/*.o \
    --whole-archive $(cat "$WORK/build/whole.txt") "$DRIVER/test/libradv.a" --no-whole-archive \
    --start-group "$WORK"/sdk/out/linux-amd64/*.a "$LIB/libc++.a" "$LIB/libc++experimental.a" "$LIB/libc++abi.a" "$LIB/libunwind.a" --end-group \
    --as-needed "$LIB/libkernel.so" "$LIB/libSceLibcInternal.so" "$LIB/libSceAgc.so" "$LIB/libSceAgcDriver.so" "$LIB/libSceVideoOut.so" "$LIB/libSceSystemService.so" "$LIB/libSceAudioOut.so" "$LIB/libScePad.so" "$LIB/libSceUserService.so" "$STUB.so"
}
# Links twice, the first time only to see which functions of the console are used. The second program has a table of them.
connect_with_table() {
  python3 -I "$HERE/tools/imports.py" none > "$WORK/imports.S"
  for round in 1 2; do
    "$TOOLS/bin/prospero-clang" -c "$WORK/imports.S" -o "$WORK/imports.o"
    connect "$@" "$WORK/imports.o"
    [ $round = 2 ] || python3 -I "$HERE/tools/imports.py" "$TOOLS/bin/llvm-nm" "$LINKED" "$WRAPPED" > "$WORK/imports.S"
  done
}
if [ -z "$ONLY_UPDATES" ]; then
LINKED=$PROGRAM
connect_with_table -e update_entry --no-dynamic-linker --version-script "$HERE/app/symbols.map" -o "$PROGRAM" "$T/app_crt.o" "$WORK/update_start.o" "$WORK/build_number_$BUILD_NUMBER.o"
APP_ID=$APP_ID APP_TITLE=$APP_TITLE python3 -I - "$HERE/app/param.json" > "$WORK/param.json" <<'PYTHON'
import json, os, sys
app = json.loads(open(sys.argv[1]).read().replace("99872", os.environ["APP_ID"].removeprefix("PPSA")))
app["localizedParameters"]["en-US"]["titleName"] = os.environ["APP_TITLE"]
json.dump(app, sys.stdout, indent=2)
PYTHON
MORE_STUBS=$STUB.so sh "$HERE/../graphics/pack-app.sh" "$T" "$VULKAN" "$PROGRAM" "$WORK/param.json" "$OUT/$APP_ID"
# With the names next to the program, game.log can name the places of a crash.
"$TOOLS/bin/llvm-nm" -n -C --defined-only "$PROGRAM" | python3 -I "$HERE/tools/place_names.py" "$OUT/$APP_ID/names.bin"
fi
[ -z "$UPDATES" ] || . "$HERE/build-updates.sh"
# A crash of an earlier game or build is looked up here too, so its names stay. Without the code they take about 8 MB instead of 140. The last 100 are kept.
[ "$ONLY_UPDATES" ] || { "$TOOLS/bin/llvm-objcopy" --only-keep-debug "$PROGRAM" "$PROGRAM.new"; mv "$PROGRAM.new" "$PROGRAM"; }
ls -t "$WORK"/symbols/*.elf | tail -n +101 | while IFS= read -r old; do rm -f "$old"; done
if [ "$FILES" != none ]; then mkdir "$OUT/$APP_ID/game"; cp "$FILES"/* "$OUT/$APP_ID/game/"; fi
echo "$APP_TITLE $ID"
