#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# xrecomp360-ps5-runtime/make-pkg.sh for Linux: packs an app folder into a fake-signed .pkg with PS5 UltraPack 3.0.0 and makes the same checks.
# Only a console that was opened for homebrew installs it. A package of a game holds that game's files: it is for the owner of that copy only.
# usage: make-pkg.sh <app folder> <output folder>
set -e
TOOLS=${PKG_TOOLS:?Set PKG_TOOLS}; APP=$(cd "$1" && pwd); mkdir -p "$2"; OUT=$(cd "$2" && pwd)
NATIVE="$TOOLS/ultrapack/PS5 UltraPack/_internal/backend/native"; PACKWRIGHT=$TOOLS/packwright/opt/packwright/Packwright
export DOTNET_BUNDLE_EXTRACT_BASE_DIR="$TOOLS/dotnet" DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1
ultrapkg() { LD_LIBRARY_PATH="$NATIVE" "$NATIVE/ultrapkg-tool" "$@"; }
[ -f "$APP/eboot.bin" ] && [ -f "$APP/sce_sys/icon0.png" ] || { echo "$APP is not an app folder"; exit 1; }
param() { python3 -I -c 'import json, sys; p = json.load(open(sys.argv[1])); n = p["localizedParameters"]; print(n[n["defaultLanguage"]]["titleName"] if sys.argv[2] == "title" else p[sys.argv[2]])' "$APP/sce_sys/param.json" "$1"; }
ID=$(param contentId); TITLE_ID=$(param titleId); VERSION=$(param contentVersion); TITLE=$(param title)
WORK=$(mktemp -d "$OUT/.make-pkg.XXXXXX"); trap 'rm -rf "$WORK"' EXIT; trap 'exit 130' INT; trap 'exit 143' TERM; mkdir "$WORK/temp" "$WORK/pkg" "$WORK/app"
# The game's files are linked, so the copy takes no room. Everything else is copied, because the packer may change it.
for item in "$APP"/* "$APP"/.[!.]*; do
  [ -e "$item" ] || continue
  case "$(basename "$item")" in game|addons|disc[1-9]*) cp -al "$item" "$WORK/app/" ;; *) cp -a "$item" "$WORK/app/" ;; esac
done
find "$WORK/app" \( -name .DS_Store -o -name '._*' \) -delete; mkdir -p "$WORK/app/sce_sys/about"
# UltraPack adds a file sce_sys/about/right.sprx of its own that looks like one of Sony's encrypted modules. A line of text takes its place, as on the Mac.
[ -f "$WORK/app/sce_sys/about/right.sprx" ] || echo "Made with PS5 RecompForge. No Sony module is included." > "$WORK/app/sce_sys/about/right.sprx"
(cd "$APP" && find . -type f ! -path './sce_sys/*' ! -name .DS_Store ! -name '._*' -printf '%s %T@ %p\n' | sort -k3) > "$WORK/before"
ultrapkg build "$WORK/app" "$WORK/pkg" --content-id "$ID" --title-id "$TITLE_ID" --title "$TITLE" --version "$VERSION" --level "${LEVEL:-4}" --temp "$WORK/temp" > "$WORK/build.log" 2>&1 || { tail -20 "$WORK/build.log"; exit 1; }
(cd "$APP" && find . -type f ! -path './sce_sys/*' ! -name .DS_Store ! -name '._*' -printf '%s %T@ %p\n' | sort -k3) | cmp -s - "$WORK/before" || { echo "The packer changed the game's files"; exit 1; }
rm -rf "$WORK/app" "$WORK/temp"; mkdir "$WORK/temp"
set -- "$WORK"/pkg/*.pkg; [ $# = 1 ] && [ -f "$1" ] || { echo "No package was made"; exit 1; }
echo "=== Checks of PS5 UltraPack"; ultrapkg validate "$1" --temp "$WORK/temp"
BLOCKS=0; ultrapkg verify-blocks "$1" > "$WORK/blocks.log" 2>&1 || BLOCKS=$?
grep -v "^\[blocks\]" "$WORK/blocks.log" || true
[ $BLOCKS = 0 ] && grep -q '"bad":0,' "$WORK/blocks.log" || { echo "The check of the package's blocks failed"; exit 1; }
echo "=== Check of Packwright"; "$PACKWRIGHT" verify "$1"
echo "=== Unpacked again and compared"; ultrapkg extract-inner "$1" "$WORK/back" > "$WORK/back.log" 2>&1 || { tail -5 "$WORK/back.log"; exit 1; }
cut -d' ' -f3- "$WORK/before" > "$WORK/files"
# UltraPack writes the PS5's magic number at the start and the signature data at the end of a program, so only what is between is compared.
middle() { tail -c +5 "$1" | head -c $(($(stat -c %s "$APP/$NAME") - 1028)) | sha256sum; }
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
