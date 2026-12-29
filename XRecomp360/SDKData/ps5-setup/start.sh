#!/bin/sh
# Starts the Linux virtual machine and makes its x86-64 system usable. Safe to run again. Stop it with: ./start.sh stop
cd "$(dirname "$0")" || exit 1; export LIMA_HOME="$PWD/home"
if [ "$1" = stop ]; then exec lima/bin/limactl stop ps5check; fi
case "$(lima/bin/limactl list ps5check --format '{{.Status}}' 2>/dev/null)" in
  Running) ;;
  "") lima/bin/limactl start --tty=false --name=ps5check ps5check.yaml || exit 1 ;;
  *) lima/bin/limactl start --tty=false ps5check || exit 1 ;;
esac
# Rosetta needs /proc before the first Intel program starts. The first start has no x86-64 system yet.
./vm.sh sh -c '[ -d /x64/etc ] || exit 0; mountpoint -q /x64/proc || { mkdir -p /x64/shared; mount -t proc proc /x64/proc; mount --bind /dev /x64/dev; mount --bind /sys /x64/sys; mount --bind /shared /x64/shared; cp /etc/resolv.conf /x64/etc/; }
# The compiler for ARM, with the libraries and the loader it needs. Without it, the builds use the Intel one.
[ -x /usr/lib/llvm-20/bin/clang ] || exit 0
show() { mountpoint -q "/x64$2" || { mkdir -p "/x64$2" && mount --bind "$1" "/x64$2" && mount -o remount,bind,ro "/x64$2"; }; }
show /usr/lib/aarch64-linux-gnu /usr/lib/aarch64-linux-gnu && show /usr/lib/llvm-20 /usr/lib/llvm-20-arm64 && ln -sfn aarch64-linux-gnu/ld-linux-aarch64.so.1 /x64/usr/lib/ld-linux-aarch64.so.1' && echo "The PS5 build system is ready."
