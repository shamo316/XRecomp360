#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Runs the made-up game of ../tools/make_disc_test.py, which is on two discs, on x86-64 Linux with a simulated console. It starts on the Mac.
# usage: run-discs.sh [<folder to keep the project in>]
set -e
cd "$(dirname "$0")/.."; REXGLUE=${REXGLUE:-../../ThirdParty/rexglue-prebuilt-0.16.1/mac-arm64/bin/rexglue}
if [ "$1" ]; then mkdir -p "$1"; P=$(cd "$1" && pwd); else P=$(mktemp -d); trap 'rm -rf "$P"' EXIT; fi
mkdir -p "$P/project"; python3 tools/make_disc_test.py "$P"
printf '[project]\nname = "discs"\nsdk_version = "0.16.1"\ngame_root = "%s"\n[entrypoint]\nfile_path = "%s/default.xex"\nout_directory_path = "generated/default"\n' "$P/game" "$P/game" > "$P/project/discs_manifest.toml"
"$REXGLUE" codegen "$P/project/discs_manifest.toml" > "$P/codegen.log" 2>&1 || { cat "$P/codegen.log"; exit 1; }
./build-game.sh "$P/project" discs PPSA99874 "Disc test" "$P/game" test > "$P/run.log" 2>&1 || { tail -40 "$P/run.log"; exit 1; }
# Each line is in the log and on the console.
sed -n 's/^.* kernel: \(discs: .*\)$/\1/p' "$P/run.log" > "$P/found.txt"
# 0 says that a request was taken, and a wait of 258 (00000102) that the disc has not come.
cat > "$P/wanted.txt" <<'WANTED'
discs: disc1, open 00000000
discs: asked for 2, got 00000000, wait 00000000
discs: disc2, open 00000000
discs: asked for 1, got 00000000, wait 00000000
discs: disc1, open 00000000
discs: asked for 3, got 00000000, wait 00000102
discs: disc1, open 00000000
discs: cancelled 1, wait 00000000
discs: end
WANTED
if diff "$P/wanted.txt" "$P/found.txt"; then echo "PASS a game on two discs"; else echo "FAIL, see above. < is wanted and > was found"; tail -30 "$P/run.log"; exit 1; fi
