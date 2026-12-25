#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds the graphics test for the PS5 into out/, as a program for websrv and as an installed app. Needs the Linux virtual machine of ThirdParty/ps5-check, with the
# PS5_Mesa source in /root/radv/src. The driver is only compiled again when something changed.
# OUT=none leaves the results in Linux, where the game builds use them, and writes nothing next to this script.
# PS5_Vulkan is read from ThirdParty/ps5-graphics, or from /root/ps5-vulkan in Linux when it is not there.
set -e
cd "$(dirname "$0")"
VM=${PS5_CHECK:-../../ThirdParty/ps5-check}; N=ps5-graphics-$$; T=$VM/shared/$N
mkdir -p "$T/rexglue/app" "$T/selftest"; trap 'rm -rf "$T"' EXIT
mkdir "$T/graphics"; cp -R include src test app build-driver.sh build-test.sh build-app.sh pack-app.sh "$T/graphics/"
mkdir "$T/vulkan"; V=$VM/../ps5-graphics/PS5_Vulkan; [ ! -d "$V" ] || cp -R "$V/tooling" "$V/runtime" "$T/vulkan/"
cp ../selftest/icon0.png "$T/selftest/"; cp ../rexglue/app/ps5.x "$T/rexglue/app/"; cp -R ../rexglue/src "$T/rexglue/"
"$VM/vm.sh" x64 sh -c "set -e; export PS5_PAYLOAD_SDK=/root/ps5sdk MESON='python3 /root/meson/meson.py'
mkdir -p /root/radv; rm -rf /root/radv/rexglue /root/radv/selftest /root/radv/graphics/src /root/radv/graphics/test /root/radv/graphics/app /root/radv/vulkan
cp -Rp /shared/$N/rexglue /shared/$N/selftest /shared/$N/vulkan /root/radv/; mkdir -p /root/radv/graphics
[ -d /root/radv/vulkan/tooling ] || cp -R /root/ps5-vulkan/tooling /root/ps5-vulkan/runtime /root/radv/vulkan/
cp -R /shared/$N/graphics/src /shared/$N/graphics/test /shared/$N/graphics/app /shared/$N/graphics/*.sh /root/radv/graphics/
mkdir -p /root/radv/graphics/include/ps5platform; cd /shared/$N/graphics/include/ps5platform
for f in *; do cmp -s \$f /root/radv/graphics/include/ps5platform/\$f || cp \$f /root/radv/graphics/include/ps5platform/; done
{ sh /root/radv/graphics/build-driver.sh /root/radv/src /root/radv/work 2>&1 || touch /root/radv/driver.failed; } | tee /root/radv/driver.log
[ ! -f /root/radv/driver.failed ] || { rm /root/radv/driver.failed; exit 1; }
sh /root/radv/graphics/build-test.sh /root/radv/src /root/radv/work /shared/$N/out
sh /root/radv/graphics/build-app.sh /root/radv/src /root/radv/vulkan /root/radv/work /shared/$N/out"
if [ "$OUT" = none ]; then echo "The driver is ready."; exit; fi
rm -rf out/RecompForgeGraphics out/PPSA99871; mkdir -p out; cp -R "$T/out/RecompForgeGraphics" "$T/out/PPSA99871" out/
echo "Ready: $PWD/out/RecompForgeGraphics and $PWD/out/PPSA99871"
