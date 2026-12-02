#!/bin/bash
# Write build/rootfs/root.hfs to the card's partition 2 (type 0xAF, made by format-card.sh), tablet in
# TWRP. Run from Git Bash with MSYS_NO_PATHCONV=1. The image goes through the FAT partition gzip-compressed
# (TWRP's /tmp is RAM), is decompressed onto the partition, read back and checked, then deleted.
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
[ -n "$P2" ] || { echo "no partition 2"; exit 1; }
# The partition must be exactly the volume's size: HFS+ keeps its alternate volume header in the
# partition's second-to-last sector, where fsck looks for it. Set entry 2's length (MBR offset 474,
# LE32 sectors) to the image's, growing or shrinking p2 in place; nothing else on the card changes.
# p2 is the last partition, so growing only needs room before the end of the card.
if [ $((P2 * 1024)) -ne "$BYTES" ]; then
  SECT=$((BYTES / 512))
  CARD=$(( $($A shell "awk '\$4==\"mmcblk1\"{print \$3}' /proc/partitions" | tr -d '\r') * 2 ))
  START2=$(( $($A shell 'cat /sys/block/mmcblk1/mmcblk1p2/start' | tr -d '\r') ))
  [ $((START2 + SECT)) -le "$CARD" ] || { echo "the image does not fit on the card after p2's start"; exit 1; }
  echo "partition 2 is $P2 KiB, the image $((BYTES / 1024)) KiB: setting its length to $SECT sectors"
  LEN=$IOS/build/card/p2len.bin       # not /tmp: adb.exe cannot see Git Bash's /tmp
  printf "$(printf '\\x%02x\\x%02x\\x%02x\\x%02x' $((SECT & 255)) $((SECT >> 8 & 255)) $((SECT >> 16 & 255)) $((SECT >> 24 & 255)))" > "$LEN"
  [ "$(stat -c %s "$LEN")" = 4 ] || { echo "length not written"; exit 1; }
  $A push "$(cygpath -m "$LEN" 2>/dev/null || echo "$LEN")" /tmp/p2len.bin >/dev/null
  $A shell "umount /sdpe 2>/dev/null; [ \$(wc -c < /tmp/p2len.bin) = 4 ] && \
            dd if=/tmp/p2len.bin of=/dev/block/mmcblk1 bs=1 seek=474 count=4 conv=notrunc 2>/dev/null && sync && \
            (blockdev --rereadpt /dev/block/mmcblk1 || busybox blockdev --rereadpt /dev/block/mmcblk1); sleep 2; grep mmcblk1 /proc/partitions"
  P2=$($A shell "awk '\$4==\"mmcblk1p2\"{print \$3}' /proc/partitions" | tr -d '\r')
  [ $((P2 * 1024)) -eq "$BYTES" ] || { echo "partition 2 resize failed ($P2 KiB)"; exit 1; }
fi

# The image is mostly zeros: push it gzip-compressed (a few MB instead of 1 GiB over adb) and
# decompress it straight into the partition. The read-back sha256 still covers the whole image.
GZ=$IMG.gz
if [ ! -f "$GZ" ] || [ "$GZ" -ot "$IMG" ]; then gzip -1 -c "$IMG" > "$GZ"; fi
$A shell 'mkdir -p /sdpe; mount | grep -q sdpe || mount -t vfat /dev/block/mmcblk1p1 /sdpe'
$A push "$(cygpath -m "$GZ" 2>/dev/null || echo "$GZ")" /sdpe/root.hfs.gz | tail -1
$A shell "cd /sdpe && gzip -t root.hfs.gz && echo 'compressed image on card: OK' && \
          gzip -dc root.hfs.gz | dd of=/dev/block/mmcblk1p2 bs=1048576 2>&1 | tail -1 && sync && \
          [ \"\$(dd if=/dev/block/mmcblk1p2 bs=1048576 count=$((BYTES / 1048576)) 2>/dev/null | sha256sum | cut -d' ' -f1)\" = $SUM ] && \
          echo 'partition 2 read back: sha256 OK'; rm -f /sdpe/root.hfs.gz; sync"
