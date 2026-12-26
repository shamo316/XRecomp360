#!/bin/sh
# Builds the Mac package of ReXGlue that the app carries, because ReXGlue has published none for 0.16.0: its own build stops at a function that needs
# macOS 26. The source is the unchanged tag with RecompStudio/SDKData/sdk-patches/0.16.0-mac.patch. The patch also holds repairs for games. It publishes nothing and changes nothing in the source folder.
# Needs CMake, Ninja, Xcode and the Vulkan SDK in VULKAN_SDK. The package goes to ThirdParty/rexglue-prebuilt-0.16.0, and its SHA-256 belongs into SDKCatalog.swift.
# usage: tools/make_mac_sdk.sh [folder with the source of the tag, by default ThirdParty/rexglue-sdk-0.16.0]
set -e
export TZ=UTC LC_ALL=C
VERSION=0.16.0; ROOT=$(cd "$(dirname "$0")/.." && pwd); SOURCE=$(cd "${1:-$ROOT/ThirdParty/rexglue-sdk-$VERSION}" && pwd)
: "${VULKAN_SDK:?Set VULKAN_SDK, for example by the setup-env.sh of the Vulkan SDK}"
COMMIT=$(sed -n 's/^ *commit: "\([0-9a-f]*\)".*/\1/p' "$ROOT/RecompStudio/Services/ReXGlue/SDKCatalog.swift")
[ "$(git -C "$SOURCE" rev-parse HEAD)" = "$COMMIT" ] && [ -z "$(git -C "$SOURCE" status --porcelain --ignore-submodules=none)" ] || { echo "$SOURCE is not the unchanged source at $COMMIT"; exit 1; }
OUT=${OUT:-$ROOT/ThirdParty/rexglue-prebuilt-$VERSION}; [ ! -e "$OUT" ] || { echo "$OUT is there already"; exit 1; }
# A neutral folder, because compilers write paths into programs. The home folder is a made-up one, so that CMake does not register the package.
WORK=/private/tmp/xrecomp360-sdk; rm -rf "$WORK"; mkdir -m 700 "$WORK"; trap 'rm -rf "$WORK"' EXIT; mkdir "$WORK/home"
cp -cR "$SOURCE" "$WORK/src"; ln -s "$VULKAN_SDK" "$WORK/vulkan"; cd "$WORK/src"
git apply "$ROOT/RecompStudio/SDKData/sdk-patches/$VERSION-mac.patch"
FLAGS="-march=armv8-a -ffile-prefix-map=$WORK/src=rexglue -ffile-prefix-map=$VULKAN_SDK=vulkan"
export HOME="$WORK/home" VULKAN_SDK="$WORK/vulkan" PATH="$WORK/vulkan/bin:$PATH"
cmake --preset mac-arm64 -DREXGLUE_BUILD_TESTS=OFF "-DCMAKE_C_FLAGS=$FLAGS" "-DCMAKE_CXX_FLAGS=$FLAGS" > "$WORK/configure.log" 2>&1 || { tail -30 "$WORK/configure.log"; exit 1; }
for config in Release RelWithDebInfo Debug; do
  echo "Building $config"; nice ninja -C out/build/mac-arm64 -f "build-$config.ninja" install > "$WORK/$config.log" 2>&1 || { grep -A5 "error:\|FAILED" "$WORK/$config.log" | head -30; exit 1; }
done
PACKAGE=$WORK/src/out/install/mac-arm64; rm -rf "$PACKAGE/bin/logs"
"$PACKAGE/bin/rexglue" --version; rm -rf "$PACKAGE/bin/logs"
cp "$ROOT/RecompStudio/SDKData/sdk-patches/$VERSION-mac.patch" "$PACKAGE/licenses/changes.patch"
echo "Built from https://github.com/rexglue/rexglue-sdk at $COMMIT with the changes in changes.patch. ReXGlue's authors did not make this package." > "$PACKAGE/licenses/changes.txt"
echo "Looking for private words"
{ id -un; id -F; id -F | tr ' ' '\n'; scutil --get ComputerName; scutil --get LocalHostName; git -C "$ROOT" config --get-all user.email; } | awk 'length($0) > 3 && $0 != "XRecomp360"' | sort -u > "$WORK/words"; [ -s "$WORK/words" ]
# Two home folders are not from here: an example in a header of SDL, and the one in which LunarG built the Vulkan loader.
if grep -rlaiF -f "$WORK/words" "$PACKAGE" || grep -rhaoE "/Users/[A-Za-z0-9._-]+" "$PACKAGE" | grep -vxE "/Users/(bob|lunarg)"; then echo "The package holds these private words or files with them"; exit 1; fi
mkdir "$WORK/out"; mv "$PACKAGE" "$WORK/out/mac-arm64"; (cd "$WORK/out" && ditto -c -k --norsrc --noextattr --keepParent mac-arm64 "rexglue-sdk-$VERSION-mac-arm64.zip")
mkdir -p "$(dirname "$OUT")"; cp -cR "$WORK/out" "$OUT"
stat -f "%z bytes" "$OUT"/*.zip; shasum -a 256 "$OUT"/*.zip | cut -d' ' -f1
