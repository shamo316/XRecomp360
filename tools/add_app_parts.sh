#!/bin/sh
# A build phase of the app. It puts two things into XRecomp360.app, so that a Mac without developer tools can make a .pkg:
# the source folder of the PS5 runtime as it is, with its own licence (GPL-3.0), and the helper that reads executables, compiled.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd); CONTENTS=${1:-$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH}
[ -d "$CONTENTS" ] || { echo "error: There is no app at $CONTENTS"; exit 1; }
rsync -a --delete --delete-excluded --exclude=/out --exclude=/graphics/out --exclude=/rexglue/out --exclude=.DS_Store "$ROOT/recompstudio-ps5-runtime/" "$CONTENTS/Resources/PS5Runtime/"

# The helper finds the ReXGlue libraries when it is started, so no path of this Mac goes into it.
SDK=$ROOT/ThirdParty/rexglue-prebuilt-0.15.0/mac-arm64; SOURCE=$ROOT/RecompStudio/SDKData/xexinfo
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"; WORK=$ROOT/.build/xexinfo-for-app; KEY=$(cat "$SOURCE"/* "$0" | shasum -a 256 | cut -c1-16)
if [ ! -x "$WORK/$KEY/xexinfo" ]; then
  if [ ! -d "$SDK" ] || ! command -v cmake > /dev/null || ! command -v ninja > /dev/null; then
    echo "warning: The helper is not in the app, because CMake, Ninja or ThirdParty/rexglue-prebuilt-0.15.0 is missing. The app then builds it on the Mac of each person."; exit 0
  fi
  rm -rf "$WORK"; mkdir -p "$WORK"
  # Xcode's own settings would change the build.
  env -i HOME="$HOME" PATH="$PATH" MACOSX_DEPLOYMENT_TARGET=14.0 sh -e -c 'cmake -G Ninja -S "$1" -B "$2/work" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DCMAKE_SKIP_RPATH=ON -DCMAKE_CXX_FLAGS="-ffile-prefix-map=$4=." -DCMAKE_PREFIX_PATH="$3" -Drexglue_DIR="$3/lib/cmake/rexglue"
    cmake --build "$2/work"' sh "$SOURCE" "$WORK" "$SDK" "$ROOT" > "$WORK.log" 2>&1 || { cat "$WORK.log"; echo "error: The helper could not be built"; exit 1; }
  strip "$WORK/work/xexinfo"; mkdir "$WORK/$KEY"; mv "$WORK/work/xexinfo" "$WORK/$KEY/"; rm -rf "$WORK/work"
fi
mkdir -p "$CONTENTS/Helpers"; cp "$WORK/$KEY/xexinfo" "$CONTENTS/Helpers/xexinfo-0.15.0"
codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$CONTENTS/Helpers/xexinfo-0.15.0"
