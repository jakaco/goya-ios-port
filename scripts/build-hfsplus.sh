#!/bin/bash
# Build the 'hfsplus' tool from planetbeing/libdmg-hfsplus (src/libdmg-hfsplus) for editing the HFS+ ramdisk
# without kernel HFS support. Output: toolchain/bin/hfsplus
set -euo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
B=$HOME/build-hfsplus
rm -rf "$B"; mkdir -p "$B"
cmake -S "$IOS/src/libdmg-hfsplus" -B "$B" -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 >/dev/null
make -C "$B" -j"$(nproc)" hfsplus 2>&1 | tail -3
cp "$B/hfs/hfsplus" "$IOS/toolchain/bin/hfsplus"
ls -l "$IOS/toolchain/bin/hfsplus"
