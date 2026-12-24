#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Packs an app folder (eboot.bin, sce_sys, sce_module and the game's files) into a fake-signed .pkg with PS5 UltraPack 3.0.0 and checks it.
# Only a console that was opened for homebrew installs it. A package of a game holds that game's files: it is for the owner of that copy only.
# The files are packed as they are. Nothing is decrypted, and the app folder is not changed. usage: make-pkg.sh <app folder> <output folder>
set -e
HERE=$(cd "$(dirname "$0")" && pwd); TOOLS=${PKG_TOOLS:-$HERE/../ThirdParty/pkg-tools}; TOOLS=$(cd "$TOOLS" && pwd)
APP=$(cd "$1" && pwd); mkdir -p "$2"; OUT=$(cd "$2" && pwd)
NATIVE="$TOOLS/ultrapack/PS5 UltraPack.app/Contents/Resources/backend/native"; PACKWRIGHT=$TOOLS/packwright/Packwright.app/Contents/MacOS/Packwright
ultrapkg() { DYLD_FALLBACK_LIBRARY_PATH="$NATIVE" "$NATIVE/ultrapkg-tool" "$@"; }
field() { python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); l=d["localizedParameters"]; print(d[sys.argv[2]] if sys.argv[2] in d else l[l["defaultLanguage"]]["titleName"])' "$APP/sce_sys/param.json" "$1"; }
[ -f "$APP/eboot.bin" ] && [ -f "$APP/sce_sys/icon0.png" ] || { echo "$APP is not an app folder"; exit 1; }
WORK=$(mktemp -d "$OUT/.make-pkg.XXXXXX"); trap 'rm -rf "$WORK"' EXIT; mkdir "$WORK/temp" "$WORK/pkg"
# UltraPack adds a file sce_sys/about/right.sprx of its own that looks like one of Sony's encrypted modules. We do not hand that on:
# a line of text takes its place. The copy shares its data with the app folder (APFS), so it takes no room.
cp -cR "$APP" "$WORK/app"; find "$WORK/app" -name .DS_Store -delete; mkdir -p "$WORK/app/sce_sys/about"
[ -f "$WORK/app/sce_sys/about/right.sprx" ] || echo "Made with PS5 RecompForge. No Sony module is included." > "$WORK/app/sce_sys/about/right.sprx"
ultrapkg build "$WORK/app" "$WORK/pkg" --content-id "$(field contentId)" --title-id "$(field titleId)" --title "$(field titleName)" --version "$(field contentVersion)" --level "${LEVEL:-4}" --temp "$WORK/temp" > "$WORK/build.log" 2>&1 || { tail -20 "$WORK/build.log"; exit 1; }
set -- "$WORK"/pkg/*.pkg; [ $# = 1 ] && [ -f "$1" ] || { echo "No package was made"; exit 1; }
echo "=== Checks of PS5 UltraPack"; ultrapkg validate "$1" --temp "$WORK/temp"; ultrapkg verify-blocks "$1" | grep -v "^\[blocks\]"
echo "=== Check of Packwright"; "$PACKWRIGHT" verify "$1"
echo "=== Unpacked again and compared"; ultrapkg extract-inner "$1" "$WORK/back" > "$WORK/back.log" 2>&1 || { tail -5 "$WORK/back.log"; exit 1; }
(cd "$APP" && find . -type f ! -path './sce_sys/*' ! -name .DS_Store | sort) > "$WORK/files"
python3 -I - "$APP" "$WORK/back" "$WORK/files" <<'PYTHON'
import mmap, os, sys
app, back, names = sys.argv[1:]
count = 0
for name in open(names).read().splitlines():
    a, b = os.path.join(app, name), os.path.join(back, name)
    signed = name.endswith((".prx", "eboot.bin"))  # UltraPack writes the PS5's magic number and the signature data at the end
    if not os.path.isfile(b): sys.exit(name + " is missing")
    if not signed and os.path.getsize(a) != os.path.getsize(b): sys.exit(name + " has another size")
    if os.path.getsize(a):
        with open(a, "rb") as fa, open(b, "rb") as fb:
            x, y = mmap.mmap(fa.fileno(), 0, access=mmap.ACCESS_READ), mmap.mmap(fb.fileno(), 0, access=mmap.ACCESS_READ)
            at, end = (4, len(x) - 1024) if signed else (0, len(x))
            while at < end:
                step = min(end - at, 1 << 24)
                if x[at:at + step] != y[at:at + step]: sys.exit(name + " differs")
                at += step
    count += 1
print(count, "files are the same (the program and its library apart from the signature data)")
if b"No Sony module" not in open(os.path.join(back, "sce_sys/about/right.sprx"), "rb").read(): sys.exit("right.sprx is not ours")
PYTHON
mv "$1" "$OUT/"; echo "Ready: $OUT/$(basename "$1")"
