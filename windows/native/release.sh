#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Makes the signed list of updates for a finished installer of package.sh: XRecomp360-Windows.json and XRecomp360-Windows.json.sig. It publishes nothing.
# All three files belong to the GitHub release v<version>. Each release marked as latest needs appcast.xml for the Mac app and these two files for Windows:
# a release for only one of them carries the files of the other one along unchanged. When files are added to a release that is out: the .exe first, the .json last.
# The signing key is the one of tools/release.sh, in the Keychain of the release Mac under the account XRecomp360. macOS asks whether sign_update may use it.
# usage: release.sh <XRecomp360-v<version>-Win.exe> <file with what is new> <output folder>, with SPARKLE=<folder of generate_keys and sign_update>
# For tests: TEST_KEY=<private key as .pem> signs with openssl, and VERSION and BUILD are those of the installer.
set -e
HERE=$(cd "$(dirname "$0")" && pwd); REPO=$(cd "$HERE/../.." && pwd); EXE=$1; NOTES=$2; mkdir -p "$3"; OUT=$(cd "$3" && pwd)
setting() { grep -o "$1 = [^;]*" "$REPO/RecompStudio.xcodeproj/project.pbxproj" | sort -u | sed 's/.* = //' | tail -1; }
VERSION=${VERSION:-$(setting MARKETING_VERSION)}; BUILD=${BUILD:-$(setting CURRENT_PROJECT_VERSION)}
[ "$(basename "$EXE")" = "XRecomp360-v$VERSION-Win.exe" ] || { echo "The installer is not of version $VERSION"; exit 1; }
[ -s "$NOTES" ] || { echo "$NOTES is missing. The app shows it as What's New."; exit 1; }
if [ -z "$TEST_KEY" ]; then
  PUBLIC=$(python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb"))["SUPublicEDKey"])' "$REPO/RecompStudio/Info.plist")
  [ "$("$SPARKLE/generate_keys" --account XRecomp360 -p)" = "$PUBLIC" ] || { echo "The signing key for updates is not in this Keychain, or it is not the one that the app knows"; exit 1; }
  # package.sh wrote this next to the installer: what the app inside knows.
  python3 -I -c 'import json, sys; known = json.load(open(sys.argv[1])); sys.exit(not (known["key"] == sys.argv[2] and known["feed"].startswith("https://github.com/") and known["build"] == int(sys.argv[3])))' "${EXE%.exe}.update.json" "$PUBLIC" "$BUILD" ||
    { echo "The app in the installer has another key, address or build number. It is one for tests"; exit 1; }
fi
LIST=$OUT/XRecomp360-Windows.json; rm -f "$LIST" "$LIST.sig"
python3 -I - "$EXE" "$NOTES" "$VERSION" "$BUILD" > "$LIST" <<'P'
import hashlib, json, os, sys
exe, notes, version, build = sys.argv[1:]
with open(exe, "rb") as f:
    digest = hashlib.file_digest(f, "sha256").hexdigest() if hasattr(hashlib, "file_digest") else hashlib.sha256(f.read()).hexdigest()
with open(notes, encoding="utf-8") as f:
    text = f.read().strip()
print(json.dumps({"platform": "windows", "version": version, "build": int(build), "tag": "v" + version, "file": os.path.basename(exe), "size": os.path.getsize(exe), "sha256": digest, "notes": text}, indent=1, ensure_ascii=False))
P
if [ -n "$TEST_KEY" ]; then ${OPENSSL:-openssl} pkeyutl -sign -rawin -inkey "$TEST_KEY" -in "$LIST" | base64 > "$LIST.sig"; else "$SPARKLE/sign_update" --account XRecomp360 -p "$LIST" > "$LIST.sig"; fi
[ "$(python3 -I -c 'import base64, sys; print(len(base64.b64decode(open(sys.argv[1]).read())))' "$LIST.sig")" = 64 ] || { echo "The list is not signed"; rm -f "$LIST.sig"; exit 1; }
! grep -qF -e "$HOME" -e "$(basename "$HOME")" "$LIST" || { echo "The list names a folder of this computer"; exit 1; }
echo "Ready: $LIST and $LIST.sig, for $EXE"
