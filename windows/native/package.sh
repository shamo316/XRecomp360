#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Makes the installer of the Windows app that needs no Linux, with everything but the two package tools. It publishes nothing.
# The version and build number are those of the Mac app. For tests, VERSION, BUILD, FEED and KEY can be others.
# usage: package.sh <output folder> <folder with>
#   parts      made by make_parts.sh
#   hosttools  made by build_tools.sh
#   licences   made by make_licences.py
#   llvm       bin/{clang++,ld.lld,llvm-nm,llvm-objcopy,llvm-objdump}.exe and lib/clang/20/include of LLVM 20.1.8 for Windows
#   webview2   the unpacked microsoft.web.webview2.1.0.4443.33.nupkg
#   mingw      llvm-mingw 20261215
#   run.sh     runs a Windows program, here with Wine. Inno Setup 7.1.1 is installed there in C:\inno
#   dl         python.zip (python-3.13.11-embed-amd64.zip) and pillow.whl (pillow-13.0.0-cp313-cp313-win_amd64.whl)
set -e
HERE=$(cd "$(dirname "$0")" && pwd); mkdir -p "$1"; OUT=$(cd "$1" && pwd); FROM=$(cd "$2" && pwd); REPO=$(cd "$HERE/../.." && pwd)
setting() { grep -o "$1 = [^;]*" "$REPO/XRecomp360.xcodeproj/project.pbxproj" | sort -u | sed 's/.* = //' | tail -1; }
info() { python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb"))[sys.argv[2]])' "$REPO/XRecomp360/Info.plist" "$1"; }
VERSION=${VERSION:-$(setting MARKETING_VERSION)}; BUILD=${BUILD:-$(setting CURRENT_PROJECT_VERSION)}; [ -n "$VERSION" ] && [ -n "$BUILD" ]
# The Windows list of updates lies next to the one of the Mac app and is signed with the same key.
FEED=${FEED:-$(info SUFeedURL | sed 's|appcast.xml$|XRecomp360-Windows.json|')}; KEY=${KEY:-$(info SUPublicEDKey)}
check() { [ "$(shasum -a 256 "$FROM/dl/$1" | cut -d' ' -f1)" = "$2" ] || { echo "$1 is not the expected file"; exit 1; }; }
check python.zip 1ec066fb61ba5e8c73e29e048cd07c26850f74585e3a116005135b31b8004890; check pillow.whl 9dda0788a9932776a75d8bcc020076edc308ce2508b51f6739a45e3158b3fc42
(cd "$REPO/xrecomp360-ps5-runtime/rexglue" && shasum -a 256 app/* rexglue-0.16.1*.patch $(find effects -type f ! -name .DS_Store)) | sort > "$FROM/runtime.now"; sort "$FROM/parts/runtime.sha256" | grep -F -x -f "$FROM/runtime.now" | cmp -s - "$FROM/runtime.now" || { echo "The parts are not from this version of the runtime. Build a game with it, then run make_parts.sh again"; exit 1; }
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT; A=$WORK/XRecomp360; mkdir -p "$A/app/native" "$A/app/python" "$A/app/data"
zipped() { find . -type f -exec touch -t 202601010000 {} +; find . -type f | sed 's|^\./||' | sort | TZ=UTC zip -q -X "$@" -@; }
# The tools, as one file: Windows unpacks thousands of small files slowly, and the setup does it faster.
T=$WORK/tools; mkdir -p "$T/llvm/bin" "$T/llvm/lib/clang/20"
for name in clang++ ld.lld llvm-nm llvm-objcopy llvm-objdump; do cp "$FROM/llvm/bin/$name.exe" "$T/llvm/bin/"; done
cp -R "$FROM/llvm/lib/clang/20/include" "$T/llvm/lib/clang/20/"; cp -R "$FROM/parts" "$T/parts"; cp -R "$FROM/hosttools" "$T/host"
find "$T" \( -name .DS_Store -o -name logs -o -name '._*' \) -prune -exec rm -rf {} +
names_nobody() { ! grep -rlF -e "$HOME" -e "$(basename "$HOME")" "$1" || { echo "These files name a folder of this computer"; exit 1; }; }
names_nobody "$T"
(cd "$T" && find . -type f | sort | tr '\n' '\0' | xargs -0 shasum -a 256 | shasum -a 256 | cut -c1-16) > "$A/app/native/tools.version"
(cd "$T" && zipped "$A/app/native/tools.zip"); rm -rf "$T"
# Python, with Pillow and the app's own folder on its list. That list also keeps out other Pythons on the PC.
(cd "$A/app/python" && unzip -q "$FROM/dl/python.zip" && unzip -q "$FROM/dl/pillow.whl" && printf 'python313.zip\r\n.\r\n..\\engine\r\n' > python313._pth)
cp -R "$HERE/../app/engine" "$HERE/../app/web" "$A/app/"; cp "$HERE/build_ps5.py" "$A/app/native/"
for name in profiles known-problems.json licences; do cp -R "$REPO/XRecomp360/SDKData/$name" "$A/app/data/"; done
printf '%s' "$VERSION" > "$A/app/VERSION"; cp "$REPO/LICENSE" "$A/LICENSE.txt"
FEED=$FEED KEY=$KEY BUILD=$BUILD python3 -I -c 'import json, os; print(json.dumps({"feed": os.environ["FEED"], "key": os.environ["KEY"], "build": int(os.environ["BUILD"])}, indent=1))' > "$A/app/data/update.json"
sh "$HERE/window/build.sh" "$FROM/mingw" "$FROM/webview2" "$VERSION" "$BUILD" "$WORK/window"; cp "$WORK/window/XRecomp360.exe" "$WORK/window/WebView2Loader.dll" "$A/"; cp "$WORK/window/icon.png" "$A/app/web/"
cp -R "$FROM/licences/" "$A/app/data/licences/"; cp "$FROM/webview2/LICENSE.txt" "$A/app/data/licences/WebView2.txt"
"$FROM/run.sh" cmd /c type 'C:\inno\license.txt' > "$A/app/data/licences/Inno-Setup.txt" 2> /dev/null || true  # unins000.exe is a part of it
# Nothing goes out without the licence texts of what is in it.
for file in LICENSE.txt app/python/LICENSE.txt app/python/pillow-13.0.0.dist-info/licenses/LICENSE $(for name in ReXGlue-SDK FidelityFX-FSR FXAA Frame-generation-and-SMAA FidelityFX-SDK SMAA WebView2 Inno-Setup LLVM mingw-w64 FreeBSD PS5_Mesa/license PS5_Mesa/MIT PS5_Mesa/notices ReXGlue/rexglue-NOTICE ReXGlue/disasm/COPYING ReXGlue/FFmpeg/COPYING.LGPLv2.1 ReXGlue/SDL3/LICENSE ReXGlue/glslang/LICENSE ReXGlue/libmspack/COPYING.LIB ReXGlue/zstd/LICENSE; do echo "app/data/licences/$name.txt"; done); do
  [ -s "$A/$file" ] || { echo "The licence text $file is missing. Run make_licences.py"; exit 1; }
done
for file in README.txt SOURCES.txt; do sed 's/$/\r/' "$HERE/$file" > "$A/$(basename "$file")"; done
find "$A" \( -name .DS_Store -o -name __pycache__ -o -name '._*' \) -prune -exec rm -rf {} +
names_nobody "$A"
# The C++ library names the home folder in which the makers of llvm-mingw built it, that of their user runner. No other home folder may be there.
HOMES=$(dirname "$HOME")/; ! strings -a "$A/XRecomp360.exe" | grep -F "$HOMES" | grep -vF "${HOMES}runner/" || { echo "XRecomp360.exe names a folder of this computer"; exit 1; }
CHECK=$(cd "$REPO" && cd "$(git rev-parse --git-common-dir)" && pwd)/privacy/check.py; [ ! -f "$CHECK" ] || python3 "$CHECK" folder "$A" > "$WORK/found" || true
# Python and WebView2Loader.dll are unchanged from their publishers, tools.zip was looked at above, XRecomp360.exe is a program, and update.json has to know the address. The licence texts name their authors.
FOUND=$(sed '$d' "$WORK/found" 2>/dev/null | grep -v -e '^app/python/' -e '^app/native/tools.zip:' -e '^XRecomp360.exe:' -e '^WebView2Loader.dll: ' -e '^app/data/update.json:' -e '^app/web/icon.png: picture' -e '^app/data/licences/.*: matches @g[m]ail$' || true); [ -z "$FOUND" ] || { echo "$FOUND"; exit 1; }
FILE=XRecomp360-v$VERSION-Win; rm -f "$OUT/$FILE.exe"
cp "$HERE/installer.iss" "$WORK/"; mkdir "$WORK/out"; sed -i.old 's/$/\r/' "$WORK/installer.iss"
windows() { printf 'Z:%s' "$1" | tr / '\\'; }
"$FROM/run.sh" 'C:\inno\ISCC.exe' /Q "/DVersion=$VERSION" "/DBuild=$BUILD" "/DFrom=$(windows "$A")" "/DWindow=$(windows "$WORK/window")" "/DOut=$(windows "$WORK/out")" "/DResult=$FILE" "$(windows "$WORK/installer.iss")" > "$WORK/inno.log" 2>&1 || { cat "$WORK/inno.log"; exit 1; }
# Inno Setup packs what was looked at above. Its own part must not name this computer either, in letters of one byte or two.
! { grep -qaF "$(basename "$HOME")" "$WORK/out/$FILE.exe" || tr -d '\000' < "$WORK/out/$FILE.exe" | grep -qaF "$(basename "$HOME")"; } || { echo "The installer names this computer"; exit 1; }
mv "$WORK/out/$FILE.exe" "$OUT/"; cp "$A/app/data/update.json" "$OUT/$FILE.update.json"  # for release.sh, not for the release
echo "Ready: $OUT/$FILE.exe, version $VERSION, build $BUILD"; ls -l "$OUT/$FILE.exe" | awk '{print $5 " bytes"}'; shasum -a 256 "$OUT/$FILE.exe" | cut -d' ' -f1
