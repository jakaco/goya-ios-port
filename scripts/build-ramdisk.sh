#!/bin/bash
# Build the goyawifi ramdisk: the darwin-on-arm debug ramdisk (src/ramdisk, unchanged) plus ramdisk/overlay.
#   /etc/rc.goya   bring-up report, called at the end of /etc/rc.boot
#   /System/Library/LaunchDaemons/com.goya.update.plist   sync every 30 s
# Needs toolchain/bin/hfsplus (build-hfsplus.sh). Output: build/ramdisk/ramdisk.dmg
set -euo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
H=$IOS/toolchain/bin/hfsplus
O=$IOS/build/ramdisk
W=$HOME/build-ramdisk
rm -rf "$W"; mkdir -p "$W" "$O"
cp "$IOS/src/ramdisk/ramdisk.dmg" "$W/rd.img"
cd "$W"
sed 's/\r$//' "$IOS/ramdisk/overlay/etc/rc.goya" > rc.goya
"$H" rd.img extract /etc/rc.boot rc.boot
# Run the report just before rc.boot's final "exit 0" (once).
grep -q rc.goya rc.boot || sed -i 's|^exit 0$|[ -f /etc/rc.goya ] \&\& /bin/sh /etc/rc.goya\n\nexit 0|' rc.boot
"$H" rd.img rm /etc/rc.boot
"$H" rd.img add rc.boot /etc/rc.boot
"$H" rd.img chmod 755 /etc/rc.boot
"$H" rd.img rm /etc/rc.goya 2>/dev/null || true
"$H" rd.img add rc.goya /etc/rc.goya
"$H" rd.img chmod 755 /etc/rc.goya
# Periodic sync job (com.goya.update): the debug ramdisk has none.
sed 's/\r$//' "$IOS/ramdisk/overlay/System/Library/LaunchDaemons/com.goya.update.plist" > update.plist
"$H" rd.img rm /System/Library/LaunchDaemons/com.goya.update.plist 2>/dev/null || true
"$H" rd.img add update.plist /System/Library/LaunchDaemons/com.goya.update.plist
"$H" rd.img chmod 644 /System/Library/LaunchDaemons/com.goya.update.plist
"$H" rd.img ls /System/Library/LaunchDaemons
"$H" rd.img ls /etc | grep -E "rc\.(boot|goya)"
"$H" rd.img cat /etc/rc.boot | tail -5
cp rd.img "$O/ramdisk.dmg"
ls -l "$O/ramdisk.dmg"
