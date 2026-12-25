#!/bin/sh
# Makes releases/XRecomp360-V<version>.zip from the committed code. It publishes nothing. usage: tools/release.sh [commit]
# The build runs in a neutral folder and leaves out debug information. It stops when the app holds a path or name of this Mac or its user.
# REXGLUE_SDK is the unpacked ReXGlue package, by default ThirdParty/rexglue-prebuilt-0.15.0. It is needed for the helper xexinfo.
set -e
export TZ=UTC LC_ALL=C
ROOT=$(cd "$(dirname "$0")/.." && pwd); COMMIT=$(git -C "$ROOT" rev-parse --verify "${1:-HEAD}^{commit}")
SDK=$(cd "${REXGLUE_SDK:-$ROOT/ThirdParty/rexglue-prebuilt-0.15.0}" && pwd)
WORK=/private/tmp/xrecomp360-release; rm -rf "$WORK"; mkdir -m 700 "$WORK"; trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/src/ThirdParty"; git -C "$ROOT" archive "$COMMIT" | tar -x -C "$WORK/src"
# A copy and not a link, because the compiler would write the real path into the helper. APFS shares the data.
cp -cR "$SDK" "$WORK/src/ThirdParty/rexglue-prebuilt-0.15.0"
# One test reads a sample package of ReXGlue's source, which is next to the ReXGlue package.
SAMPLES=rexglue-sdk/tests/fixtures/filesystem; mkdir -p "$WORK/src/ThirdParty/$SAMPLES"; cp "$SDK/../$SAMPLES/stfs_con.bin" "$WORK/src/ThirdParty/$SAMPLES/"
cd "$WORK/src"
echo "Testing"; swift test > "$WORK/test.log" 2>&1 || { grep -E "✘|error:" "$WORK/test.log"; exit 1; }; grep "Test run with" "$WORK/test.log"
echo "Building"; xcodebuild -project RecompStudio.xcodeproj -scheme RecompStudio -configuration Release -derivedDataPath "$WORK/data" build > "$WORK/build.log" 2>&1 || { grep -E "error:" "$WORK/build.log"; exit 1; }
APP=$WORK/data/Build/Products/Release/XRecomp360.app
[ -x "$APP/Contents/Helpers/xexinfo-0.15.0" ] || { echo "The helper xexinfo is not in the app"; exit 1; }
# The debug information names source folders. The signature has to be made again after it is gone.
strip "$APP/Contents/MacOS/XRecomp360"
codesign --force --sign - --options runtime --preserve-metadata=identifier,entitlements "$APP"
VERSION=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist")

echo "Looking for private words"
{ id -un; id -F; id -F | tr ' ' '\n'; scutil --get ComputerName; scutil --get LocalHostName; git config --get-all user.name; git config --get-all user.email; echo /Users/; echo "$ROOT"; } |
  awk 'length($0) > 3 && $0 != "XRecomp360"' | sort -u > "$WORK/words"
[ -s "$WORK/words" ]
if grep -rlaiF -f "$WORK/words" "$APP" > "$WORK/found" || find "$APP" | sed "s|^$WORK||" | grep -iF -f "$WORK/words" >> "$WORK/found"; then
  echo "The app holds private words, so there is no release:"; sed "s|^$WORK||" "$WORK/found"; exit 1
fi
codesign --verify --deep --strict "$APP"

mkdir -p "$ROOT/releases"; ZIP=$ROOT/releases/XRecomp360-V$VERSION.zip; [ ! -e "$ZIP" ] || { echo "$ZIP is there already"; exit 1; }
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$APP" "$WORK/app.zip"
mkdir "$WORK/back"; ditto -x -k "$WORK/app.zip" "$WORK/back"; codesign --verify --deep --strict "$WORK/back/XRecomp360.app"
mv "$WORK/app.zip" "$ZIP"; echo "Ready: $ZIP, from $(echo "$COMMIT" | cut -c1-8)"; shasum -a 256 "$ZIP" | cut -d' ' -f1
