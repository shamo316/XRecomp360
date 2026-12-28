#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Tests ../tools/update_copy.sh: which files of a project get a new date when the same or another game is built. It runs on the Mac or on Linux.
set -e
cd "$(dirname "$0")/.."; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/a/project/generated/x" "$T/a/project/src" "$T/a/rexglue"; A=$T/a/project; C=$T/copy
echo one > "$A/generated/x/same.h"; echo two > "$A/generated/x/changed.cpp"; echo three > "$A/generated/x/gone.cpp"; echo four > "$A/src/a hook.cpp"; echo tool > "$T/a/rexglue/old.sh"
find "$T/a" -type f -exec touch -t 202001010000 {} +
fail() { echo "FAIL $1"; exit 1; }
run() { sh tools/update_copy.sh "$1" "$C"; diff -r "$1" "$C" || fail "$2: the copy is not the same"; }
past() { find "$C/project" -type f -exec touch -t 202101010000 {} +; touch -t 202201010000 "$T/mark"; }
new() { (cd "$C/project" && find . -type f -newer "$T/mark" | sort | tr '\n' ' '); }
touch -t 202201010000 "$T/mark"; run "$T/a" "first time"
[ "$(new | wc -w | tr -d ' ')" = 5 ] || fail "first time: every file must be new, but: $(new)"
past; run "$T/a" "nothing changed"; [ -z "$(new)" ] || fail "nothing changed, but new are: $(new)"
# The Mac's date of a file must not matter, only its content.
touch "$A/generated/x/same.h"; echo 2 > "$A/generated/x/changed.cpp"; touch -t 201901010000 "$A/generated/x/changed.cpp"; rm "$A/generated/x/gone.cpp"
rm "$T/a/rexglue/old.sh"; echo tool > "$T/a/rexglue/new.sh"
run "$T/a" "one file changed"; [ "$(new)" = "./generated/x/changed.cpp " ] || fail "only changed.cpp must be new, but: $(new)"
mkdir -p "$T/b/project/generated/x" "$T/b/rexglue"; echo other > "$T/b/project/generated/x/same.h"
past; run "$T/b" "another game"; [ "$(new)" = "./generated/x/same.h " ] || fail "another game: $(new)"
past; run "$T/a" "the first game again"; [ "$(new)" = "./generated/x/changed.cpp ./generated/x/same.h ./src/a hook.cpp " ] || fail "the first game again: $(new)"
past; rm "$C.dates-are-kept"; run "$T/a" "after a stop"; [ "$(new | wc -w | tr -d ' ')" = 4 ] || fail "after a stop every file must be new, but: $(new)"
echo "PASS the dates of a project's files"
