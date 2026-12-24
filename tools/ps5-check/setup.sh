set -e
# /proc is mounted before anything runs, because Rosetta needs it.
mkdir -p /x64; tar xzf /shared/base.tar.gz -C /x64
mount -t proc proc /x64/proc; mount --bind /dev /x64/dev; mount --bind /sys /x64/sys
mkdir -p /x64/shared; mount --bind /shared /x64/shared; cp /etc/resolv.conf /x64/etc/
