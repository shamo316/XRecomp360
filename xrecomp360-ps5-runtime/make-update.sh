#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Gives the program of a small update the start and the end that the console wants. PS5 UltraPack 3.0.0 does that to every program that it packs, so the
# program is packed alone, without the game, and taken out again. Both are checked as for a real package. The package itself is thrown away.
# usage: make-update.sh <update.prx from rexglue/build-game.sh> <new file>
set -e
HERE=$(cd "$(dirname "$0")" && pwd); TOOLS=${PKG_TOOLS:-$HERE/../ThirdParty/pkg-tools}; TOOLS=$(cd "$TOOLS" && pwd); NATIVE="$TOOLS/ultrapack/PS5 UltraPack.app/Contents/Resources/backend/native"
[ -s "$1" ] || { echo "There is no program at $1"; exit 1; }
WORK=$(mktemp -d "$(dirname "$2")/.make-update.XXXXXX"); trap 'rm -rf "$WORK"' EXIT; mkdir -p "$WORK/app/sce_sys"
# A package needs an eboot.bin, whichever it is. The copies share their data on the Mac's disk.
cp -c "$1" "$WORK/app/update.prx" 2>/dev/null || cp "$1" "$WORK/app/update.prx"; cp -c "$1" "$WORK/app/eboot.bin" 2>/dev/null || cp "$1" "$WORK/app/eboot.bin"
cp "$HERE/selftest/icon0.png" "$HERE/rexglue/app/param.json" "$WORK/app/sce_sys/"
LEVEL=1 PKG_TOOLS=$TOOLS "$HERE/make-pkg.sh" "$WORK/app" "$WORK/pkg"
DYLD_FALLBACK_LIBRARY_PATH="$NATIVE" "$NATIVE/ultrapkg-tool" extract-inner "$WORK"/pkg/*.pkg "$WORK/back" > "$WORK/back.log" 2>&1 || { tail -5 "$WORK/back.log"; exit 1; }
SIZE=$(stat -f %z "$1"); middle() { tail -c +5 "$1" | head -c $((SIZE - 1028)) | shasum -a 256; }
[ "$(middle "$1")" = "$(middle "$WORK/back/update.prx")" ] || { echo "The update differs from the program that was built"; exit 1; }
[ "$(head -c 4 "$WORK/back/update.prx" | xxd -p)" = "$(head -c 4 "$WORK/back/eboot.bin" | xxd -p)" ] || { echo "The update was not finished"; exit 1; }
mv "$WORK/back/update.prx" "$2"; echo "Ready: $2"
