#!/bin/bash
# Write build/rootfs/root.hfs to the card's partition 2 (type 0xAF, made by format-card.sh), tablet in
# TWRP. Run from Git Bash with MSYS_NO_PATHCONV=1. The image goes through the FAT partition (TWRP's /tmp
# is RAM), is checked, written with dd, read back and checked again, then deleted from the FAT side.
set -euo pipefail
S=47900ae3dafbd000
IOS=$(cd "$(dirname "$0")/.." && pwd)
A="adb -s $S"
IMG=$IOS/build/rootfs/root.hfs
[ -f "$IMG" ] || { echo "no $IMG: run build-rootfs.sh"; exit 1; }
BYTES=$(stat -c %s "$IMG")
SUM=$(sha256sum "$IMG" | cut -d' ' -f1)

# Only the SD card's partition 2, and only if it is type 0xAF and big enough.
[ "$($A shell 'cat /sys/block/mmcblk1/device/type' | tr -d '\r')" = SD ] || { echo "mmcblk1 is not an SD card"; exit 1; }
# MBR entry 2 type byte (offset 466); BusyBox od prints it in octal: 0xAF = 257
TYPE=$($A shell 'dd if=/dev/block/mmcblk1 bs=1 skip=466 count=1 2>/dev/null | od -b' | awk 'NR==1{print $2}' | tr -d '\r')
[ "$TYPE" = 257 ] || { echo "partition 2 is type (octal) '$TYPE', not 0xAF: run format-card.sh"; exit 1; }
P2=$($A shell "awk '\$4==\"mmcblk1p2\"{print \$3}' /proc/partitions" | tr -d '\r')
[ -n "$P2" ] && [ $((P2 * 1024)) -ge "$BYTES" ] || { echo "partition 2 too small ($P2 KiB)"; exit 1; }

$A shell 'mkdir -p /sdpe; mount | grep -q sdpe || mount -t vfat /dev/block/mmcblk1p1 /sdpe'
$A push "$(cygpath -m "$IMG" 2>/dev/null || echo "$IMG")" /sdpe/root.hfs | tail -1
$A shell "cd /sdpe && [ \"\$(sha256sum root.hfs | cut -d' ' -f1)\" = $SUM ] && echo 'image on card: sha256 OK' && \
          dd if=root.hfs of=/dev/block/mmcblk1p2 bs=1048576 2>&1 | tail -1 && sync && \
          [ \"\$(dd if=/dev/block/mmcblk1p2 bs=1048576 count=$((BYTES / 1048576)) 2>/dev/null | sha256sum | cut -d' ' -f1)\" = $SUM ] && \
          echo 'partition 2 read back: sha256 OK'; rm -f /sdpe/root.hfs; sync"
