#!/bin/bash
# Extract and decrypt the root filesystem of an iPad 2 IPSW (WSL). Apple's files are not redistributed:
# each user downloads their own IPSW and runs this.
# Usage: extract-rootfs.sh <ipsw> <rootfs-dmg-name> <vfdecrypt-key>
#   iOS 6.1.3 (10B329) iPad2,1: 048-2634-005.dmg, key from The iPhone Wiki or
#   https://api.ipsw.me/v4/keys/ipsw/iPad2,1/10B329 ("RootFileSystem").
# Output: build/ios/<build>/rootfs.hfs (raw HFS+), checked with 'hfsplus ls /'.
# Needs toolchain/bin/dmg (build-hfsplus.sh) and unzip.
set -euo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
IPSW=$1; DMG=$2; KEY=$3
BUILD=$(basename "$IPSW" | sed -E 's/.*_([0-9A-Za-z]+)_Restore\.ipsw/\1/')
O=$IOS/build/ios/$BUILD
mkdir -p "$O"
cd "$O"
[ -f "$DMG" ] || unzip -o -q "$IPSW" "$DMG"
ls -l "$DMG"
head -c 8 "$DMG" | grep -q encrcdsa || { echo "$DMG is not a FileVault (encrcdsa) image"; exit 1; }
"$IOS/toolchain/bin/dmg" extract "$DMG" rootfs.hfs -k "$KEY" | tail -3
ls -l rootfs.hfs
"$IOS/toolchain/bin/hfsplus" rootfs.hfs ls / | head -40
rm -f "$DMG"
