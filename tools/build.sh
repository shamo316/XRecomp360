#!/bin/sh
# Builds the app into DerivedData and saves the full output.
cd "$(dirname "$0")/.." || exit 1
mkdir -p docs/logs
xcodebuild -project RecompStudio.xcodeproj -scheme RecompStudio -derivedDataPath DerivedData -configuration "${1:-Debug}" build > docs/logs/xcodebuild.log 2>&1
code=$?
grep -E '(error|warning): ' docs/logs/xcodebuild.log | sort -u
tail -2 docs/logs/xcodebuild.log
exit $code
