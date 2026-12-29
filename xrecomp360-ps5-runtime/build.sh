#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds the console tests into out/homebrew. Runs inside Linux with ps5-payload-sdk; build-on-mac.sh calls it there.
# It signs nothing and sends nothing to a console.
set -e
cd "$(dirname "$0")"
SDK=${PS5_PAYLOAD_SDK:?Set PS5_PAYLOAD_SDK to the folder of ps5-payload-sdk}
rm -rf out; mkdir out

build() { # source folder, name on the console, libraries
  dir=$1; name=$2; shift 2
  app=out/homebrew/$name; mkdir -p "$app/sce_sys"
  id=$(cat "$dir"/*.c $(ls "$dir"/*.h 2>/dev/null) | sha256sum | cut -c1-8)
  "$SDK/bin/prospero-clang" -std=gnu11 -O2 -Wall -Wextra -Werror -DBUILD="\"$id\"" "$dir/main.c" -o "$app/eboot.elf" "$@"
  "$SDK/bin/prospero-strip" --strip-debug "$app/eboot.elf"
  cp selftest/icon0.png "$app/sce_sys/icon0.png"
  # Every imported name must exist in one of the stubs that the program lists. The console resolves them when it starts.
  nm -D --undefined-only "$app/eboot.elf" | awk '{print $NF}' | sort -u > out/imports.txt
  for lib in $(readelf -d "$app/eboot.elf" | sed -n 's/.*NEEDED.*\[\(.*\)\]/\1/p'); do
    f="$SDK/target/lib/$(echo "$lib" | sed 's/\.sprx$/.so/')"; [ -f "$f" ] || { echo "no stub for $lib"; exit 1; }
    nm -D --defined-only "$f" | awk '{print $NF}'
  done | sort -u > out/stubs.txt
  missing=$(comm -23 out/imports.txt out/stubs.txt)
  [ -z "$missing" ] || { echo "Not in any stub: $missing"; exit 1; }
  echo "$name $id: $(wc -l < out/imports.txt) imported names, all found" | tee -a out/build.txt
  rm out/imports.txt out/stubs.txt
}

build selftest RecompForgeTest -lSceVideoOut -lSceAudioOut -lScePad -lSceUserService -lSceSystemService
build systest RecompForgeSystem

# The system test uses mostly normal system calls, so it can run on Linux first.
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
clang-20 -std=gnu11 -O2 -Wall -Wextra -Werror -DBUILD='"linux"' systest/main.c tests/fake_system.c -lpthread -lrt -o "$T/t"
(cd "$T" && ./t) > out/systest-linux.txt 2>&1 || { cat out/systest-linux.txt; echo "The system test failed on Linux"; exit 1; }
tail -1 out/systest-linux.txt
