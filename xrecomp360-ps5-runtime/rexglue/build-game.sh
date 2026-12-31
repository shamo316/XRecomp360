#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds a game's ReXGlue project into an app for the PS5, or with "test" runs it on x86-64 Linux with a simulated console.
# The project must be recompiled already. The output holds code made from the game and, after unpacking, the game's files.
# It is for the owner of that copy only: never publish it.
# APP_VERSION is the version of the app that builds it, and APP_PLATFORM is Mac or Windows, for the log.
# BUILD_NUMBER is the number of the program, TITLE_ID the game's and GAME_CHECK a check of its default.xex
# and MAKER a number of the copy of XRecomp360, see app/update.h. With UPDATE_OUT, a new folder,
# only a small update with that number is made, into that folder. The app and the game's files stay as they are.
# ../graphics/build-on-mac.sh must have run first. usage: build-game.sh <project folder> <game name> <app id> <title> [<folder with the game's files> test]
set -e
# The project must be recompiled with the same version of ReXGlue. Its source is in /root/sdk-<version> of the virtual machine.
VERSION=${REXGLUE_VERSION:-0.16.1}; SDK=/root/sdk-$VERSION
PROJECT=$(cd "$1" && pwd); GAME=$2; APP_ID=$3; TITLE=$4; FILES=none; [ "$6" != test ] || FILES=$(cd "$5" && pwd); cd "$(dirname "$0")"
case "$APP_ID" in PPSA[0-9][0-9][0-9][0-9][0-9]) ;; *) echo "The app id must be PPSA and five digits"; exit 1;; esac
[ -f "$PROJECT/generated/default/sources.cmake" ] || { echo "There is no generated code in $PROJECT/generated/default"; exit 1; }
VM=${PS5_CHECK:-../../ThirdParty/ps5-check}; VM=$(cd "$VM" && pwd); N=ps5-game-$$; T=$VM/shared/$N
# When this is stopped early, what still runs in the virtual machine is stopped too.
finish() { code=$?; trap - EXIT; [ $code = 0 ] || "$VM/vm.sh" pkill -f '[/]root/ps5-?game' < /dev/null || true; rm -rf "$T"; exit $code; }
mkdir "$T"; trap finish EXIT; trap 'exit 130' INT; trap 'exit 143' TERM; mkdir "$T/rexglue" "$T/project" "$T/project/generated"
cp -R ../selftest ../graphics "$T/"; rm -rf "$T/graphics/out"
cp -R app effects src tests tools build.sh build-updates.sh rexglue-$VERSION*.patch "$T/rexglue/"
for folder in "$PROJECT"/generated/*/; do [ ! -f "$folder/sources.cmake" ] || cp -Rp "${folder%/}" "$T/project/generated/"; done; [ ! -d "$PROJECT/src" ] || cp -Rp "$PROJECT/src" "$T/project/"
# All games share the build folder, so that ReXGlue is compiled once.
"$VM/vm.sh" x64 sh -c "mkdir -p /root/ps5game /root/ps5gamelinux; sh /shared/$N/rexglue/tools/update_copy.sh /shared/$N /root/ps5-game"
P=/root/ps5-game; HOOKS=""
for file in "$PROJECT"/src/*.cpp; do [ -f "$file" ] || continue; case "$(basename "$file")" in *[!A-Za-z0-9_.-]*) echo "Rename $file: only letters, digits, _, . and - can be used"; exit 1;; esac; [ "$(basename "$file")" = main.cpp ] || HOOKS="$HOOKS${HOOKS:+;}$P/project/src/$(basename "$file")"; done
SET="REXGLUE_VERSION=$VERSION MAIN=game_main.cpp HOOKS=$HOOKS APP_ID=$APP_ID"
NUMBERS="BUILD_NUMBER=${BUILD_NUMBER:-1} TITLE_ID=${TITLE_ID:-0x0} GAME_CHECK=${GAME_CHECK:-0x0} MAKER=${MAKER:-0x0}"; [ -z "$UPDATE_OUT" ] || NUMBERS="$NUMBERS UPDATES=$BUILD_NUMBER ONLY_UPDATES=1"
if [ "$6" = test ]; then
  share() { cp -Rl "$1" "$T/$2" 2>/dev/null || { mkdir "$T/$2"; (cd "$1" && find . -type d -exec mkdir -p "$T/$2/{}" \; && find . -type f -exec ln "{}" "$T/$2/{}" \;); }; }
  share "$FILES" game
  # Other discs and add-ons lie next to the game's folder, as in the app for the console.
  for disc in "$(dirname "$FILES")"/disc[1-9] "$(dirname "$FILES")/addons"; do [ ! -d "$disc" ] || share "$disc" "$(basename "$disc")"; done
  "$VM/vm.sh" x64 env $SET $TEST_SETTINGS sh $P/rexglue/tests/run.sh "$SDK" $P/project/generated/default "$GAME" "/shared/$N/game" /root/ps5gamelinux
else
  "$VM/vm.sh" x64 env $SET $NUMBERS APP_TITLE="$TITLE" LOG_TITLE="$LOG_TITLE" APP_VERSION="${APP_VERSION:-unknown}" APP_PLATFORM="${APP_PLATFORM:-Mac}" PS5_PAYLOAD_SDK=/root/ps5sdk sh $P/rexglue/build.sh "$SDK" $P/project/generated/default "$GAME" none /root/ps5game /shared/$N/out /root/radv/work /root/radv/vulkan
  if [ "$UPDATE_OUT" ]; then
    mkdir "$UPDATE_OUT"; cp "$T/out/updates/update-$BUILD_NUMBER.prx" "$UPDATE_OUT/update.prx"; cp "$T/out/updates/names-$BUILD_NUMBER.bin" "$UPDATE_OUT/names.bin"; echo "Ready: $UPDATE_OUT"; exit
  fi
  A=$PROJECT/ps5/$APP_ID; mkdir -p "$A"  # the game's files in $A/game stay
  # Copied whole first, so that a full disk or a stop in the middle never leaves half of a program under its name.
  N=$A/.program-unfinished; rm -rf "$N"; cp -R "$T/out/$APP_ID/" "$N/"; [ -s "$N/eboot.bin" ] || { echo "The build made no program"; exit 1; }
  rm -rf "$A/eboot.bin" "$A/sce_sys" "$A/sce_module" "$A/names.bin"; mv "$N/names.bin" "$N/sce_sys" "$N/sce_module" "$N/eboot.bin" "$A/"; rm -rf "$N"; echo "Ready: $A"
fi
