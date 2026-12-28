#!/bin/sh
# Makes releases/XRecomp360-V<version>.dmg and releases/appcast.xml from the committed code. It publishes nothing. usage: tools/release.sh [commit]
# appcast.xml is the signed list that the app reads to find updates. Each GitHub release needs both files, and the tag V<version>.
# What is new comes from releases/V<version>-notes.md, which has to be there before. The signing key is in the Keychain of the release Mac,
# made with Sparkle's generate_keys --account XRecomp360. macOS asks once whether generate_appcast may use it.
# The build runs in a neutral folder and leaves out debug information. It stops when the app holds a path or name of this Mac or its user.
# REXGLUE_SDK is the unpacked ReXGlue package, by default ThirdParty/rexglue-prebuilt-0.16.1. It goes into the app, and the helper xexinfo is built with it.
set -e
export TZ=UTC LC_ALL=C
ROOT=$(cd "$(dirname "$0")/.." && pwd); COMMIT=$(git -C "$ROOT" rev-parse --verify "${1:-HEAD}^{commit}")
SDK=$(cd "${REXGLUE_SDK:-$ROOT/ThirdParty/rexglue-prebuilt-0.16.1}" && pwd -P)
WORK=/private/tmp/xrecomp360-release; rm -rf "$WORK"; mkdir -m 700 "$WORK"; trap 'hdiutil detach -quiet "$WORK/disk" 2>/dev/null || true; rm -rf "$WORK"' EXIT
mkdir -p "$WORK/src/ThirdParty"; git -C "$ROOT" archive "$COMMIT" | tar -x -C "$WORK/src"
# A copy and not a link, because the compiler would write the real path into the helper. APFS shares the data.
cp -cR "$SDK" "$WORK/src/ThirdParty/rexglue-prebuilt-0.16.1"
# One test reads a sample package of ReXGlue's source, which is next to the ReXGlue package.
SAMPLES=rexglue-sdk/tests/fixtures/filesystem; mkdir -p "$WORK/src/ThirdParty/$SAMPLES"; cp "$SDK/../$SAMPLES/stfs_con.bin" "$WORK/src/ThirdParty/$SAMPLES/"
cd "$WORK/src"
# isFastForLargeLists measures time, so it runs alone and not next to all the other tests.
echo "Testing"
for only in --skip --filter; do
  swift test $only isFastForLargeLists > "$WORK/test.log" 2>&1 || { grep -E "✘|error:" "$WORK/test.log"; exit 1; }
  grep "Test run with" "$WORK/test.log"
done
echo "Building"; xcodebuild -project RecompStudio.xcodeproj -scheme RecompStudio -configuration Release -derivedDataPath "$WORK/data" build > "$WORK/build.log" 2>&1 || { grep -E "error:" "$WORK/build.log"; exit 1; }
APP=$WORK/data/Build/Products/Release/XRecomp360.app
[ -x "$APP/Contents/Helpers/xexinfo-0.16.1" ] || { echo "The helper xexinfo is not in the app"; exit 1; }
[ -f "$APP/Contents/Resources/rexglue-sdk-0.16.1-mac-arm64.zip" ] || { echo "ReXGlue is not in the app"; exit 1; }
# The debug information names source folders. The signature has to be made again after it is gone.
strip "$APP/Contents/MacOS/XRecomp360"
codesign --force --sign - --options runtime --preserve-metadata=identifier,entitlements "$APP"
VERSION=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist")
FEED=$(/usr/bin/plutil -extract SUFeedURL raw -o - "$APP/Contents/Info.plist")
SPARKLE=$WORK/data/SourcePackages/artifacts/sparkle/Sparkle/bin; NOTES=$ROOT/releases/V$VERSION-notes.md
[ -s "$NOTES" ] || { echo "$NOTES is missing. The app shows it as What's New."; exit 1; }
[ "$("$SPARKLE/generate_keys" --account XRecomp360 -p)" = "$(/usr/bin/plutil -extract SUPublicEDKey raw -o - "$APP/Contents/Info.plist")" ] || { echo "The signing key for updates is not in this Keychain, or it is not the one of the app"; exit 1; }

echo "Looking for private words"
{ id -un; id -F; id -F | tr ' ' '\n'; scutil --get ComputerName; scutil --get LocalHostName; git config --get-all user.name; git config --get-all user.email; echo /Users/; echo "$ROOT"; } |
  awk 'length($0) > 3 && $0 != "XRecomp360"' | sort -u > "$WORK/words"
[ -s "$WORK/words" ]
if grep -rlaiF -f "$WORK/words" "$APP" > "$WORK/found" || find "$APP" | sed "s|^$WORK||" | grep -iF -f "$WORK/words" >> "$WORK/found"; then
  echo "The app holds private words, so there is no release:"; sed "s|^$WORK||" "$WORK/found"; exit 1
fi
codesign --verify --deep --strict "$APP"

if [ -n "$PS5_TOOLS" ]; then tools/check-version.sh "$APP" "$PS5_TOOLS"; else echo "NOT CHECKED with a made-up game. PS5_TOOLS=<folder with the PS5 tools> does that"; fi

mkdir -p "$ROOT/releases"; DMG=$ROOT/releases/XRecomp360-V$VERSION.dmg; [ ! -e "$DMG" ] || { echo "$DMG is there already"; exit 1; }
mkdir "$WORK/stage"; ditto --norsrc --noextattr --noqtn "$APP" "$WORK/stage/XRecomp360.app"; ln -s /Applications "$WORK/stage/Applications"
hdiutil create -quiet -srcfolder "$WORK/stage" -volname XRecomp360 -fs HFS+ -format UDZO "$WORK/app.dmg"

# The disk image has data of its own, so it is searched once more, unpacked. Names in it have two bytes for each letter, so the empty bytes go.
hdiutil verify -quiet "$WORK/app.dmg"; hdiutil convert -quiet "$WORK/app.dmg" -format UDTO -o "$WORK/raw"
if grep -qaiF -f "$WORK/words" "$WORK/raw.cdr" || tr -d '\000' < "$WORK/raw.cdr" | grep -qaiF -f "$WORK/words" || grep -qaiF -f "$WORK/words" "$WORK/app.dmg"; then
  echo "The disk image holds private words, so there is no release"; exit 1
fi
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$WORK/disk" "$WORK/app.dmg"
codesign --verify --deep --strict "$WORK/disk/XRecomp360.app"; [ "$(readlink "$WORK/disk/Applications")" = /Applications ]
echo "In the disk image: $(ls -A "$WORK/disk" | tr '\n' ' ')"
hdiutil detach -quiet "$WORK/disk"

echo "Signing the update. macOS may ask whether generate_appcast may use the key"
mkdir "$WORK/feed"; cp "$WORK/app.dmg" "$WORK/feed/XRecomp360-V$VERSION.dmg"; cp "$NOTES" "$WORK/feed/XRecomp360-V$VERSION.md"
"$SPARKLE/generate_appcast" --account XRecomp360 --embed-release-notes --maximum-deltas 0 --download-url-prefix "${FEED%/latest/download/appcast.xml}/download/V$VERSION/" "$WORK/feed"
grep -q "sparkle:edSignature=" "$WORK/feed/appcast.xml" && grep -q "sparkle-signatures:" "$WORK/feed/appcast.xml" || { echo "The update is not signed"; exit 1; }
if grep -aiF -f "$WORK/words" "$WORK/feed/appcast.xml"; then echo "The list of updates holds private words, so there is no release"; exit 1; fi
mv "$WORK/feed/appcast.xml" "$ROOT/releases/appcast.xml"; echo "Ready: $ROOT/releases/appcast.xml"
mv "$WORK/app.dmg" "$DMG"; echo "Ready: $DMG, from $(echo "$COMMIT" | cut -c1-8)"; shasum -a 256 "$DMG" | cut -d' ' -f1
