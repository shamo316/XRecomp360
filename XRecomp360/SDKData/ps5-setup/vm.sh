#!/bin/sh
# Runs a command as root inside the Linux virtual machine. "x64" first runs it in the x86-64 system.
P=$(cd "$(dirname "$0")" && pwd); export LIMA_HOME="$P/home"
if [ "$1" = x64 ]; then shift; set -- chroot /x64 /usr/bin/env -i HOME=/root PATH=/usr/sbin:/usr/bin:/sbin:/bin LANG=C.UTF-8 "$@"; fi
exec "$P/lima/bin/limactl" shell --workdir / ps5check sudo "$@"
