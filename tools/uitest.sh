#!/bin/sh
# Runs the UI tests. Arguments go to xcodebuild, such as -only-testing:RecompStudioUITests/AcceptanceUITests/testButtons.
# Set TEST_RUNNER_REAL_IMAGE to a disc image or package of your own to include testRealImage.
# Exports the screenshots to docs/logs/screenshots. The app opens on screen while the tests run.
cd "$(dirname "$0")/.." || exit 1
mkdir -p docs/logs
rm -rf DerivedData/ui.xcresult docs/logs/screenshots
for mode in good bad; do
  mkdir -p "DerivedData/synthetic/$mode"
  python3 -I tools/make_synthetic_xex.py "DerivedData/synthetic/$mode/default.xex" "$mode" || exit 1
done
for disc in 1 2; do
  mkdir -p "DerivedData/synthetic/disc$disc"
  python3 -I tools/make_synthetic_xex.py "DerivedData/synthetic/disc$disc/default.xex" good "$disc/2" || exit 1
done
xcodebuild -project RecompStudio.xcodeproj -scheme RecompStudio -derivedDataPath DerivedData \
  -destination 'platform=macOS,arch=arm64' -resultBundlePath DerivedData/ui.xcresult "$@" test > docs/logs/uitest.log 2>&1
code=$?
grep -E "[.]swift:[0-9]+: error: |Test Case.*(passed|failed)|\*\* TEST" docs/logs/uitest.log
xcrun xcresulttool export attachments --path DerivedData/ui.xcresult --output-path docs/logs/screenshots > /dev/null 2>&1
# Remove the settings that the tests made. The names are unique to the tests.
for file in "$HOME"/Library/Preferences/com.recompstudio.app.test.RecompStudioUI-*.plist; do
  [ -e "$file" ] && defaults delete "$(basename "$file" .plist)" > /dev/null 2>&1; rm -f "$file"
done
# Give the screenshots readable names.
python3 -I - <<'PY'
import json, os
folder = 'docs/logs/screenshots'
for test in json.load(open(f'{folder}/manifest.json')):
    for item in test['attachments']:
        name = item['suggestedHumanReadableName']
        if name[:2].isdigit():
            os.rename(f"{folder}/{item['exportedFileName']}", f"{folder}/{name.split('_')[0]}.png")
PY
exit $code
