#!/bin/bash
# Build the 'hfsplus' and 'dmg' tools from planetbeing/libdmg-hfsplus (src/libdmg-hfsplus) for editing the HFS+ ramdisk
# without kernel HFS support, and for decrypting IPSW root filesystem DMGs. Output: toolchain/bin/{hfsplus,dmg}
set -euo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
B=$HOME/build-hfsplus
# OpenSSL 3 made HMAC_CTX opaque: apply patches/libdmg-hfsplus-openssl3.patch once
if git -C "$IOS/src/libdmg-hfsplus" apply --check "$IOS/patches/libdmg-hfsplus-openssl3.patch" 2>/dev/null; then
  git -C "$IOS/src/libdmg-hfsplus" apply "$IOS/patches/libdmg-hfsplus-openssl3.patch"
fi
rm -rf "$B"; mkdir -p "$B"
cmake -S "$IOS/src/libdmg-hfsplus" -B "$B" -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 >/dev/null
make -C "$B" -j"$(nproc)" hfsplus dmg-bin 2>&1 | tail -3
cp "$B/hfs/hfsplus" "$IOS/toolchain/bin/hfsplus"
cp "$B/dmg/dmg" "$IOS/toolchain/bin/dmg"
ls -l "$IOS/toolchain/bin/hfsplus" "$IOS/toolchain/bin/dmg"
