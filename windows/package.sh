#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Packs the version of the Windows app that uses WSL into one zip file. It is not released, native/package.sh makes the released one. In the zip: this folder's app, and the parts that both apps share, which are copied as they are.
# usage: package.sh <version> <output folder>
set -e
cd "$(dirname "$0")"; VERSION=$1; mkdir -p "$2"; OUT=$(cd "$2" && pwd); REPO=$(cd .. && pwd); [ -n "$VERSION" ]
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT; A=$WORK/XRecomp360; mkdir "$A"
cp -R app "$A/app"; cp "$REPO/RecompStudio/Resources/Assets.xcassets/AppIcon.appiconset/icon_32@2x.png" "$A/app/web/icon.png"; mv "$A/app/linux/README.txt" "$A/README.txt"; cp "$REPO/LICENSE" "$A/LICENSE.txt"
# cmd.exe and Notepad want the line ends of Windows.
for file in XRecomp360.cmd Uninstall.cmd; do sed 's/$/\r/' "$file" > "$A/$file"; done
sed 's/$/\r/' app/launcher.ps1 > "$A/app/launcher.ps1"
printf '%s' "$VERSION" > "$A/app/VERSION"
mkdir "$A/app/data"; for name in profiles known-problems.json ps5-setup sdk-patches xexinfo licences; do cp -R "$REPO/RecompStudio/SDKData/$name" "$A/app/data/"; done
rm -f "$A/app/data/ps5-setup/machine.yaml" "$A/app/data/ps5-setup/start.sh" "$A/app/data/ps5-setup/vm.sh"
# Only files that git knows, so that nothing that a build left there gets in.
mkdir "$A/app/runtime"; (cd "$REPO" && git ls-files -z recompstudio-ps5-runtime/graphics recompstudio-ps5-runtime/rexglue recompstudio-ps5-runtime/selftest recompstudio-ps5-runtime/LICENSE | xargs -0 tar cf - ) | tar xf - -C "$A/app/runtime" --strip-components 1
find "$A" \( -name .DS_Store -o -name __pycache__ -o -name '._*' \) -prune -exec rm -rf {} +
find "$A" -type f -exec touch -t 202601010000 {} +
CHECK=$(git rev-parse --git-common-dir)/privacy/check.py; 
# The one picture is the runtime's own, which the check knows by its path in the repository.
if [ -f "$CHECK" ]; then RESULT=$(python3 "$CHECK" folder "$A" || true); FOUND=$(echo "$RESULT" | sed '$d' | grep -v -e '^app/runtime/selftest/icon0.png: picture' -e '^app/web/icon.png: picture' || true); [ -z "$FOUND" ] || { echo "$FOUND"; exit 1; }; echo "$RESULT" | tail -1 | cut -d, -f1; fi
ZIP=$OUT/XRecomp360-v$VERSION-Win.zip; rm -f "$ZIP"; (cd "$WORK" && find XRecomp360 -type f | sort | TZ=UTC zip -q -X "$ZIP" -@)
echo "Ready: $ZIP"; ls -l "$ZIP" | awk '{print $5 " bytes"}'; shasum -a 256 "$ZIP" | cut -d' ' -f1
