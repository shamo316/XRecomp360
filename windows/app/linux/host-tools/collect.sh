#!/bin/sh
# Puts the two programs and the libraries of the build that they load into one folder. usage: collect.sh <output folder> <folders of the build>
set -e
OUT=$1; shift; rm -rf "$OUT"; mkdir -p "$OUT"
for name in rexglue xexinfo; do
  file=$(find "$@" -type f -name $name -perm -u+x | head -1); [ -n "$file" ] || { echo "The build made no $name"; exit 1; }
  cp "$file" "$OUT/"
done
find "$@" -name '*.so*' \( -type f -o -type l \) -exec cp -P {} "$OUT/" \;
strip "$OUT/rexglue" "$OUT/xexinfo" 2>/dev/null || true
for name in rexglue xexinfo; do
  mv "$OUT/$name" "$OUT/$name.bin"
  printf '#!/bin/sh\nhere=$(dirname "$0")\nLD_LIBRARY_PATH="$here" exec "$here/%s.bin" "$@"\n' $name > "$OUT/$name"; chmod 755 "$OUT/$name"
done
missing=$(LD_LIBRARY_PATH="$OUT" ldd "$OUT/rexglue.bin" "$OUT/xexinfo.bin" | grep "not found" || true); [ -z "$missing" ] || { echo "$missing"; exit 1; }
