#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds in the Linux virtual machine of ThirdParty/ps5-check, which must be running (see tools/ps5-check/README.md).
set -e
cd "$(dirname "$0")"
VM=${PS5_CHECK:-../ThirdParty/ps5-check}
rm -rf "$VM/shared/ps5-runtime"; mkdir "$VM/shared/ps5-runtime"
cp -R build.sh selftest systest tests "$VM/shared/ps5-runtime/"
"$VM/vm.sh" x64 env PS5_PAYLOAD_SDK=/root/ps5sdk sh /shared/ps5-runtime/build.sh
rm -rf out; cp -R "$VM/shared/ps5-runtime/out" out
rm -rf "$VM/shared/ps5-runtime"
echo "Ready: $PWD/out/homebrew"
