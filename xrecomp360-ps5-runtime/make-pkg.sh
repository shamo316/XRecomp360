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
# Only programs of macOS itself, because python3 comes with Xcode.
param() { /usr/bin/plutil -extract "$1" raw -o - "$APP/sce_sys/param.json"; }
[ -f "$APP/eboot.bin" ] && [ -f "$APP/sce_sys/icon0.png" ] || { echo "$APP is not an app folder"; exit 1; }
ID=$(param contentId); TITLE_ID=$(param titleId); VERSION=$(param contentVersion); TITLE=$(param "localizedParameters.$(param localizedParameters.defaultLanguage).titleName")
WORK=$(mktemp -d "$OUT/.make-pkg.XXXXXX"); trap 'rm -rf "$WORK"' EXIT; mkdir "$WORK/temp" "$WORK/pkg"
# UltraPack adds a file sce_sys/about/right.sprx of its own that looks like one of Sony's encrypted modules. We do not hand that on:
# a line of text takes its place. The copy shares its data with the app folder (APFS), so it takes no room.
cp -cR "$APP" "$WORK/app"; find "$WORK/app" \( -name .DS_Store -o -name '._*' \) -delete; mkdir -p "$WORK/app/sce_sys/about"
[ -f "$WORK/app/sce_sys/about/right.sprx" ] || echo "Made with PS5 RecompForge. No Sony module is included." > "$WORK/app/sce_sys/about/right.sprx"
ultrapkg build "$WORK/app" "$WORK/pkg" --content-id "$ID" --title-id "$TITLE_ID" --title "$TITLE" --version "$VERSION" --level "${LEVEL:-4}" --temp "$WORK/temp" > "$WORK/build.log" 2>&1 || { tail -20 "$WORK/build.log"; exit 1; }
set -- "$WORK"/pkg/*.pkg; [ $# = 1 ] && [ -f "$1" ] || { echo "No package was made"; exit 1; }
echo "=== Checks of PS5 UltraPack"; ultrapkg validate "$1" --temp "$WORK/temp"
# Not through a pipe, because the script would then not see that the check failed.
BLOCKS=0; ultrapkg verify-blocks "$1" > "$WORK/blocks.log" 2>&1 || BLOCKS=$?
grep -v "^\[blocks\]" "$WORK/blocks.log" || true
[ $BLOCKS = 0 ] && grep -q '"bad":0,' "$WORK/blocks.log" || { echo "The check of the package's blocks failed"; exit 1; }
echo "=== Check of Packwright"; "$PACKWRIGHT" verify "$1"
echo "=== Unpacked again and compared"; ultrapkg extract-inner "$1" "$WORK/back" > "$WORK/back.log" 2>&1 || { tail -5 "$WORK/back.log"; exit 1; }
(cd "$APP" && find . -type f ! -path './sce_sys/*' ! -name .DS_Store ! -name '._*' | sort) > "$WORK/files"
# UltraPack writes the PS5's magic number at the start and the signature data at the end of a program, so only what is between is compared.
middle() { tail -c +5 "$1" | head -c $(($(stat -f %z "$APP/$NAME") - 1028)) | shasum -a 256; }
COUNT=0
while IFS= read -r NAME; do
  A=$APP/$NAME; B=$WORK/back/$NAME
  [ -f "$B" ] || { echo "$NAME is missing"; exit 1; }
  case "$NAME" in
    *.prx|*eboot.bin) [ "$(middle "$A")" = "$(middle "$B")" ] || { echo "$NAME differs"; exit 1; } ;;
    *) cmp -s "$A" "$B" || { echo "$NAME differs"; exit 1; } ;;
  esac
  COUNT=$((COUNT + 1))
done < "$WORK/files"
[ $COUNT -gt 0 ] || { echo "The package is empty"; exit 1; }
echo "$COUNT files are the same (the program and its library apart from the signature data)"
grep -q "No Sony module" "$WORK/back/sce_sys/about/right.sprx" || { echo "right.sprx is not ours"; exit 1; }
mv "$1" "$OUT/"; echo "Ready: $OUT/$(basename "$1")"
