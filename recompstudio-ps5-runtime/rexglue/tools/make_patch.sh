#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Writes ../rexglue-<version>.patch from two folders next to each other: "a" with the untouched ReXGlue source and "b" with the changed one.
# usage: make_patch.sh <folder that holds a and b> [version]
OUT=$(cd "$(dirname "$0")/.." && pwd)/rexglue-${2:-0.16.1}.patch; cd "$1" || exit 1
git diff --no-index --no-prefix --no-renames a b | grep -vE '^(diff --git |index [0-9a-f]+\.\.|new file mode )' > "$OUT"
