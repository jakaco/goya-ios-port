#!/bin/bash
# Copy build/card/darwin to \darwin\ on the card's FAT32 partition (/sdpe in TWRP) over adb.
# Run from Git Bash with MSYS_NO_PATHCONV=1, tablet in TWRP. Leaves TWRP afterwards only with --reboot.
set -euo pipefail
S=47900ae3dafbd000
D=$(dirname "$0")/../build/card/darwin
adb -s $S shell 'mount | grep -q mmcblk1p1 || { mkdir -p /sdpe; mount -t vfat /dev/block/mmcblk1p1 /sdpe; }'
adb -s $S shell 'mkdir -p /sdpe/darwin'
for f in GoyaDarwinBoot.efi mach_kernel DeviceTree.bin ramdisk.dmg boot-args.txt SHA256SUMS; do
  adb -s $S push "$D/$f" /sdpe/darwin/
done
adb -s $S shell 'cd /sdpe/darwin && sha256sum -c SHA256SUMS'
if [ "${1:-}" = --reboot ]; then
  adb -s $S shell 'cd /; sync; umount /sdpe; busybox reboot'
fi
