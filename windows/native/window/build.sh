#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Makes XRecomp360.exe, the window of the Windows app. usage: build.sh <folder of llvm-mingw> <unpacked WebView2 SDK> <version> <build number> <output folder>
set -e
HERE=$(cd "$(dirname "$0")" && pwd); MINGW=$(cd "$1" && pwd); VIEW=$(cd "$2" && pwd); mkdir -p "$5"; OUT=$(cd "$5" && pwd); REPO=$(cd "$HERE/../../.." && pwd)
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT; NAME=$MINGW/bin/x86_64-w64-mingw32
python3 "$HERE/make_icon.py" "$REPO/RecompStudio/Resources/Assets.xcassets/AppIcon.appiconset" "$OUT/icon.ico" "$OUT/icon.png"
cp "$HERE/app.rc" "$HERE/app.manifest" "$OUT/icon.ico" "$WORK/"
(cd "$WORK" && "$NAME-windres" "-DVERSION_NUMBERS=$(echo "$3" | tr . ,),$4" "-DVERSION_TEXT=\\\"$3\\\"" app.rc -o app.o)
"$NAME-clang++" -std=c++20 -O2 -Wall -Wextra -fms-extensions -municode -mwindows -static -isystem "$VIEW/build/native/include" -ffile-prefix-map="$HERE=." "$HERE/main.cpp" "$WORK/app.o" -o "$OUT/XRecomp360.exe" \
  -lbcrypt -ldwmapi -lole32 -lshell32 -luser32 -lgdi32 -ladvapi32 -luuid
"$NAME-strip" "$OUT/XRecomp360.exe"; cp "$VIEW/build/native/x64/WebView2Loader.dll" "$OUT/"; echo "Ready: $OUT/XRecomp360.exe"
