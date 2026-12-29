#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Runs the made-up game of ../tools/make_dll_test.py, which has five DLL files and starts itself again, on x86-64 Linux with a simulated console. It starts on the Mac.
# usage: run-dlls.sh [<folder to keep the project in>]
set -e
cd "$(dirname "$0")/.."; REXGLUE=${REXGLUE:-../../ThirdParty/rexglue-prebuilt-0.16.1/mac-arm64/bin/rexglue}
if [ "$1" ]; then mkdir -p "$1"; P=$(cd "$1" && pwd); else P=$(mktemp -d); trap 'rm -rf "$P"' EXIT; fi
mkdir -p "$P/project"; python3 tools/make_dll_test.py "$P/game"
{
  printf '[project]\nname = "dlls"\nsdk_version = "0.16.1"\ngame_root = "%s"\n[entrypoint]\nfile_path = "%s/default.xex"\nout_directory_path = "generated/default"\n' "$P/game" "$P/game"
  for name in adder first second one/plug two/plug; do printf '[[modules]]\nfile_path = "%s/%s.dll"\nguest_path = "game:/%s.dll"\nout_directory_path = "generated/%s"\n' "$P/game" $name $name $(echo $name | tr / _); done
} > "$P/project/dlls_manifest.toml"
"$REXGLUE" codegen "$P/project/dlls_manifest.toml" > "$P/codegen.log" 2>&1 || { cat "$P/codegen.log"; exit 1; }
./build-game.sh "$P/project" dlls PPSA99873 "DLL test" "$P/game" test > "$P/run.log" 2>&1 || { tail -40 "$P/run.log"; exit 1; }
grep -o 'dlls: .*' "$P/run.log" | sort -u > "$P/found.txt"
sort > "$P/wanted.txt" <<'WANTED'
dlls: imported 1042
dlls: game:\first.dll gave 21105, load 00000000, address 00000000
dlls: game:\second.dll gave 30021, load 00000000, address 00000000
dlls: game:\first.dll gave 21106, load 00000000, address 00000000
dlls: game:\second.dll gave 30024, load 00000000, address 00000000
dlls: game:\one\plug.dll gave 12045, load 00000000, address 00000000
dlls: game:\two\plug.dll gave 13045, load 00000000, address 00000000
dlls: end
dlls: started again with 77
WANTED
if diff "$P/wanted.txt" "$P/found.txt"; then echo "PASS a game with five DLL files that starts itself again"; else echo "FAIL, see above. < is wanted and > was found"; tail -30 "$P/run.log"; exit 1; fi
