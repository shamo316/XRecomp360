#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds the ReXGlue test for the PS5 into out/. With "test" it runs the program on x86-64 Linux instead, with the PS5 files that can run there.
# For the PS5, ../graphics/build-on-mac.sh must have run first: it builds the graphics driver.
# Needs the Linux virtual machine of ThirdParty/ps5-check with the ReXGlue source, 0.15.0 in /root/sdk and others in /root/sdk-<version>, and the ReXGlue tools for the Mac,
# which recompile the made-up program of tools/make_test_xex.py.
set -e
VERSION=${REXGLUE_VERSION:-0.15.0}; SDK=/root/sdk; [ "$VERSION" = 0.15.0 ] || SDK=/root/sdk-$VERSION
# MAIN=saves_main.cpp builds the saves test instead, which needs a console to delete and install it on.
# APP_ID and APP_TITLE give the app another id and title, so that it can stand next to an installed one.
APP_ID=${APP_ID:-PPSA99872}
cd "$(dirname "$0")"
VM=${PS5_CHECK:-../../ThirdParty/ps5-check}; N=ps5-rexglue-$$; T=$VM/shared/$N
mkdir "$T"; trap 'rm -rf "$T"' EXIT; cp -R ../selftest "$T/selftest"; mkdir "$T/rexglue"
cp -R ../graphics "$T/graphics"; rm -rf "$T/graphics/out"
cp -R app src tests tools build.sh rexglue-$VERSION*.patch "$T/rexglue/"
REXGLUE=${REXGLUE:-../../ThirdParty/rexglue-prebuilt-$VERSION/mac-arm64/bin/rexglue}
mkdir -p "$T/picture/game"; python3 tools/make_test_xex.py "$T/picture/game/default.xex"; [ "$MAIN" ] || python3 tools/make_large_file.py "$T/picture/game/large.bin"
"$REXGLUE" init --project-name picture --xex-path "$T/picture/game/default.xex" --project-root "$T/picture/project" > "$T/codegen.log" 2>&1 &&
  "$REXGLUE" codegen "$T/picture/project/picture_manifest.toml" >> "$T/codegen.log" 2>&1 || { cat "$T/codegen.log"; exit 1; }
# A fixed place inside the machine keeps later builds short.
"$VM/vm.sh" x64 sh -c "rm -rf /root/ps5-rexglue; cp -R /shared/$N /root/ps5-rexglue"
INPUT="$SDK /root/ps5-rexglue/picture/project/generated/default picture /root/ps5-rexglue/picture/game"
if [ "$1" = test ]; then
  "$VM/vm.sh" x64 env REXGLUE_VERSION="$VERSION" ${MAIN:+MAIN="$MAIN"} sh /root/ps5-rexglue/rexglue/tests/run.sh $INPUT /root/ps5rexlinux
else
  "$VM/vm.sh" x64 env REXGLUE_VERSION="$VERSION" ${MAIN:+MAIN="$MAIN"} APP_ID="$APP_ID" APP_TITLE="${APP_TITLE:-RecompForge picture test}" PS5_PAYLOAD_SDK=/root/ps5sdk sh /root/ps5-rexglue/rexglue/build.sh $INPUT /root/ps5rex /shared/$N/out /root/radv/work /root/radv/vulkan
  rm -rf out; cp -R "$T/out" out; echo "Ready: $PWD/out/$APP_ID"
fi
