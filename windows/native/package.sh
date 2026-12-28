#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Packs the Windows app that needs no Linux into one zip file, with everything but the two package tools.
# usage: package.sh <version> <output folder> <folder with>
#   parts      made by make_parts.sh
#   hosttools  made by build_tools.sh
#   llvm       bin/{clang++,ld.lld,llvm-nm,llvm-objcopy,llvm-objdump}.exe and lib/clang/20/include of LLVM 20.1.8 for Windows
#   dl         python.zip (python-3.13.11-embed-amd64.zip) and pillow.whl (pillow-13.0.0-cp313-cp313-win_amd64.whl)
set -e
HERE=$(cd "$(dirname "$0")" && pwd); VERSION=$1; mkdir -p "$2"; OUT=$(cd "$2" && pwd); FROM=$(cd "$3" && pwd); REPO=$(cd "$HERE/../.." && pwd); [ -n "$VERSION" ]
check() { [ "$(shasum -a 256 "$FROM/dl/$1" | cut -d' ' -f1)" = "$2" ] || { echo "$1 is not the expected file"; exit 1; }; }
check python.zip 1ec066fb61ba5e8c73e29e048cd07c26850f74585e3a116005135b31b8004890; check pillow.whl 9dda0788a9932776a75d8bcc020076edc308ce2508b51f6739a45e3158b3fc42
(cd "$REPO/recompstudio-ps5-runtime/rexglue" && shasum -a 256 app/* rexglue-0.16.1*.patch) | sort > "$FROM/runtime.now"; sort "$FROM/parts/runtime.sha256" | grep -F -x -f "$FROM/runtime.now" | cmp -s - "$FROM/runtime.now" || { echo "The parts are not from this version of the runtime. Build a game with it, then run make_parts.sh again"; exit 1; }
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
for name in profiles known-problems.json licences; do cp -R "$REPO/RecompStudio/SDKData/$name" "$A/app/data/"; done
printf '%s' "$VERSION" > "$A/app/VERSION"; cp "$REPO/LICENSE" "$A/LICENSE.txt"
for file in ../XRecomp360.cmd ../Uninstall.cmd README.txt SOURCES.txt; do sed 's/$/\r/' "$HERE/$file" > "$A/$(basename "$file")"; done
sed 's/$/\r/' "$HERE/../app/launcher.ps1" > "$A/app/launcher.ps1"
find "$A" \( -name .DS_Store -o -name __pycache__ -o -name '._*' \) -prune -exec rm -rf {} +
names_nobody "$A"
CHECK=$(cd "$REPO" && cd "$(git rev-parse --git-common-dir)" && pwd)/privacy/check.py; [ ! -f "$CHECK" ] || python3 "$CHECK" folder "$A" > "$WORK/found" || true
# Python is unchanged from its publisher, and tools.zip was looked at above.
FOUND=$(sed '$d' "$WORK/found" 2>/dev/null | grep -v -e '^app/python/' -e '^app/native/tools.zip:' || true); [ -z "$FOUND" ] || { echo "$FOUND"; exit 1; }
ZIP=$OUT/XRecomp360-v$VERSION-Win.zip; rm -f "$ZIP"; (cd "$WORK" && find XRecomp360 -type f -exec touch -t 202601010000 {} + && find XRecomp360 -type f | sort | TZ=UTC zip -q -X -n .zip "$ZIP" -@)
echo "Ready: $ZIP"; ls -l "$ZIP" | awk '{print $5 " bytes"}'; shasum -a 256 "$ZIP" | cut -d' ' -f1
