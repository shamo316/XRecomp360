#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Brings the copy that a game is built from up to date. A file of the project keeps its date as long as its content is the same, and gets the
# date of now when it changes. Ninja and the compiler tell by the date what to build again, and the compiler refuses a precompiled header when
# the date of its source went back. The dates of the Mac cannot be used for that, because all games are built in the same folder.
# usage: update_copy.sh <new files> <copy>
set -e
export LC_ALL=C
NEW=$1; COPY=$2; KEPT=$COPY.dates-are-kept; LIST=$COPY.lists
sums() { (cd "$1" && find project -type f -exec sha256sum {} + | sort); }
rm -rf "$LIST"; mkdir "$LIST"
# Without the mark an earlier run was stopped, or the copy is from an older version of the app. Then every file is new.
[ -f "$KEPT" ] && [ -d "$COPY/project" ] || rm -rf "$COPY"
rm -f "$KEPT"; mkdir -p "$COPY/project"
sums "$NEW" > "$LIST/new"; sums "$COPY" > "$LIST/old"
# A line is the checksum, two characters and the name.
comm -13 "$LIST/new" "$LIST/old" | cut -c67- | (cd "$COPY" && tr '\n' '\0' | xargs -0 rm -f)
find "$COPY/project" -mindepth 1 -type d -empty -delete
comm -23 "$LIST/new" "$LIST/old" | cut -c67- > "$LIST/changed"
[ ! -s "$LIST/changed" ] || { tar -C "$NEW" -cf "$LIST/changed.tar" -T "$LIST/changed"; tar -C "$COPY" -xmf "$LIST/changed.tar"; }
find "$COPY" -mindepth 1 -maxdepth 1 ! -name project -exec rm -rf {} +
for entry in "$NEW"/*; do [ "${entry##*/}" = project ] || cp -Rp "$entry" "$COPY/"; done
rm -rf "$LIST"; touch "$KEPT"
