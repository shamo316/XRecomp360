#!/bin/sh
# Stands in for the script of the same name on the Mac, which goes into a virtual machine. Here the scripts of the PS5 runtime are in the right Linux already,
# so it only gives them the same clean environment. They are the same files as on the Mac.
[ "$1" != x64 ] || shift
cd / && exec /usr/bin/env -i HOME=/root PATH=/usr/sbin:/usr/bin:/sbin:/bin LANG=C.UTF-8 NINJA_EXTRA="$NINJA_EXTRA" "$@"
