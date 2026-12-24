#!/bin/sh
# Starts the Linux virtual machine and makes its x86-64 system usable. Safe to run again. Stop it with: ./start.sh stop
cd "$(dirname "$0")" || exit 1; export LIMA_HOME="$PWD/home"
if [ "$1" = stop ]; then exec lima/bin/limactl stop ps5check; fi
[ "$(lima/bin/limactl list ps5check --format '{{.Status}}')" = Running ] || lima/bin/limactl start --tty=false ps5check || exit 1
# Rosetta needs /proc before the first Intel program starts.
./vm.sh sh -c 'mountpoint -q /x64/proc || { mount -t proc proc /x64/proc; mount --bind /dev /x64/dev; mount --bind /sys /x64/sys; mount --bind /shared /x64/shared; cp /etc/resolv.conf /x64/etc/; }' && echo "The PS5 build system is ready."
