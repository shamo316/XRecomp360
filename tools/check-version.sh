#!/bin/sh
# Lets a finished app make a checked .pkg of a made-up game, on two copies: the PS5 tools and all output are in a folder that is removed at the end.
# usage: check-version.sh <XRecomp360.app> <folder with PS5 tools that the app has set up, off at the moment>
set -e
APP=$(cd "$1" && pwd); TOOLS=$(cd "$2" && pwd); cd "$(dirname "$0")/.."
[ -x "$TOOLS/ps5-check/start.sh" ] && [ -d "$TOOLS/pkg-tools" ] || { echo "There are no PS5 tools in $TOOLS"; exit 1; }
STATUS=$(LIMA_HOME="$TOOLS/ps5-check/home" "$TOOLS/ps5-check/lima/bin/limactl" list ps5check --format '{{.Status}}')
[ "$STATUS" = Stopped ] || { echo "The Linux system of these tools is $STATUS. A copy needs it to be off"; exit 1; }
# Short, because Lima's sockets can have only 104 letters. APFS shares the data, so the copy takes no room.
WORK=$(mktemp -d /private/tmp/xrc.XXXXXX); LOG=$WORK/log
finish() { code=$?; trap - EXIT; [ ! -x "$WORK/t/ps5-check/start.sh" ] || "$WORK/t/ps5-check/start.sh" stop > /dev/null 2>&1 || true; rm -rf "$WORK"; exit $code; }
trap finish EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
cp -Rc "$TOOLS" "$WORK/t"
for file in ps5check.yaml home/ps5check/lima.yaml home/ps5check/ssh.config; do
  file=$WORK/t/ps5-check/$file; [ ! -f "$file" ] || FROM=$TOOLS TO=$WORK/t perl -pi -e 's/\Q$ENV{FROM}\E/$ENV{TO}/g' "$file"
done
# A disc image with a hand-written program and one more file. No game content.
python3 -I tools/make_synthetic_xex.py "$WORK/default.xex" good
python3 -I - "$WORK/default.xex" "$WORK/Made Up.iso" <<'P'
import os, struct, sys
S = 2048; image = bytearray(34 * S); entry = 0
files = [("default.xex", open(sys.argv[1], "rb").read()), ("level.bin", os.urandom(3_000_000))]
image[32 * S:32 * S + 28] = b"MICROSOFT*XBOX*MEDIA" + struct.pack("<II", 33, S)
for i, (name, data) in enumerate(files):
    after = (entry + 14 + len(name) + 3) & ~3; item = struct.pack("<HHIIBB", 0, after // 4 if i + 1 < len(files) else 0, len(image) // S, len(data), 0x80, len(name)) + name.encode()
    image[33 * S + entry:33 * S + entry + len(item)] = item; image += data + bytes(-len(data) % S); entry = after
open(sys.argv[2], "wb").write(image)
P
mkdir "$WORK/out"
[ -d .build ] || echo "Building the tests first"
PS5_SETUP_ROOT="$WORK/t" FRESH_APP="$APP" FRESH_GAME="$WORK/Made Up.iso" FRESH_OUT="$WORK/out" swift test --filter gameToPackageOnAFreshMac > "$LOG" 2>&1 || { grep -E "FRESH|✘|error:" "$LOG" || tail -20 "$LOG"; exit 1; }
grep "FRESH" "$LOG" | grep -v "FRESH package"
grep -q "FRESH package .*\.pkg" "$LOG" || { echo "No package was made"; exit 1; }
echo "The app made a checked .pkg of a made-up game"
