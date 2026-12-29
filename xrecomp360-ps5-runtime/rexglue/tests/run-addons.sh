#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Runs the made-up game of ../tools/make_addon_test.py, which has add-ons, on x86-64 Linux with a simulated console. It starts on the Mac.
# The second run has one add-on less, as when a game is packed again without it.
# usage: run-addons.sh [<folder to keep the project in>]
set -e
cd "$(dirname "$0")/.."; REXGLUE=${REXGLUE:-../../ThirdParty/rexglue-prebuilt-0.16.1/mac-arm64/bin/rexglue}
if [ "$1" ]; then mkdir -p "$1"; P=$(cd "$1" && pwd); else P=$(mktemp -d); trap 'rm -rf "$P"' EXIT; fi
mkdir -p "$P/project"; python3 tools/make_addon_test.py "$P"
printf '[project]\nname = "addons"\nsdk_version = "0.16.1"\ngame_root = "%s"\n[entrypoint]\nfile_path = "%s/default.xex"\nout_directory_path = "generated/default"\n' "$P/game" "$P/game" > "$P/project/addons_manifest.toml"
"$REXGLUE" codegen "$P/project/addons_manifest.toml" > "$P/codegen.log" 2>&1 || { cat "$P/codegen.log"; exit 1; }
# The licence 5 is what the first package gives with its flag set. Its other licence has no flag and must not count.
FIRST="addons: AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA, open 00000000, licence 00000005, first"
SECOND="addons: SECOND, open 00000000, licence 00000005, other"
run() {  # <name of the run> <text that the log must hold> <lines that the game must print>
  ./build-game.sh "$P/project" addons PPSA99875 "Add-on test" "$P/game" test > "$P/$1.log" 2>&1 || { tail -40 "$P/$1.log"; exit 1; }
  # Each line is in the log and on the console. The order of the add-ons is not fixed.
  sed -n 's/^.* kernel: \(addons: .*\)$/\1/p' "$P/$1.log" | sort > "$P/$1.found"; printf '%s\n' "$3" "addons: end" | sort > "$P/$1.wanted"
  if diff "$P/$1.wanted" "$P/$1.found" && grep -q "$2" "$P/$1.log"; then echo "PASS $1"
  else echo "FAIL $1, see above. < is wanted and > was found, and the log must hold: $2"; tail -30 "$P/$1.log"; exit 1; fi
}
run "two add-ons and a broken one" "An add-on is left out: HALF" "$FIRST
$SECOND"
python3 tools/make_addon_test.py "$P" less
TEST_SETTINGS=KEEP_SAVES=1; export TEST_SETTINGS
run "an add-on that is gone" "An add-on is no longer in the package: AAAA" "$SECOND"
