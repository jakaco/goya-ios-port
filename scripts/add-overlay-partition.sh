#!/bin/bash
# Add MBR partition 3 to the SD card: 64 MiB of raw data (type 0xDA) at the 8 GiB mark, for the boot
# overlay (push-overlay.sh, applied by /etc/rc.goya.boot). Tablet in TWRP; Git Bash, MSYS_NO_PATHCONV=1.
# Only touches MBR entry 3, and only if it is empty; p1 and p2 are not changed. p2 can still grow up to
# the 8 GiB mark.
set -euo pipefail
S=47900ae3dafbd000
IOS=$(cd "$(dirname "$0")/.." && pwd)
A="adb -s $S"
START=16777216      # LBA of the 8 GiB mark
SECT=131072         # 64 MiB

[ "$($A shell 'cat /sys/block/mmcblk1/device/type' | tr -d '\r')" = SD ] || { echo "mmcblk1 is not an SD card"; exit 1; }
CARD=$(( $($A shell "awk '\$4==\"mmcblk1\"{print \$3}' /proc/partitions" | tr -d '\r') * 2 ))
[ $((START + SECT)) -le "$CARD" ] || { echo "card too small"; exit 1; }
END2=$(( $($A shell 'cat /sys/block/mmcblk1/mmcblk1p2/start' | tr -d '\r') + $($A shell 'cat /sys/block/mmcblk1/mmcblk1p2/size' | tr -d '\r') ))
[ "$END2" -le "$START" ] || { echo "p2 ends at $END2, past the overlay's start"; exit 1; }
# entry 3 = MBR bytes 478..493; must be all zeros (unused) or already ours
# (BusyBox od: octal bytes only; convert to hex here)
CUR=$($A shell 'dd if=/dev/block/mmcblk1 bs=1 skip=478 count=16 2>/dev/null | od -b' | tr -d '\r' |
      awk '{for (i = 2; i <= NF; i++) printf "%02x", strtonum("0" $i)}')
[ ${#CUR} = 32 ] || { echo "could not read MBR entry 3 ($CUR)"; exit 1; }
le32() { printf '%02x%02x%02x%02x' $(($1 & 255)) $(($1 >> 8 & 255)) $(($1 >> 16 & 255)) $(($1 >> 24 & 255)); }
WANT=00feffffdafeffff$(le32 $START)$(le32 $SECT)
if [ "$CUR" = "$WANT" ]; then echo "partition 3 already set up"; exit 0; fi
[ "$CUR" = 00000000000000000000000000000000 ] || { echo "MBR entry 3 is in use ($CUR)"; exit 1; }
E=$IOS/build/card/p3entry.bin
mkdir -p "$(dirname "$E")"
printf "$(echo "$WANT" | sed 's/../\\x&/g')" > "$E"
[ "$(stat -c %s "$E")" = 16 ] || { echo "entry not written"; exit 1; }
$A push "$(cygpath -m "$E" 2>/dev/null || echo "$E")" /tmp/p3entry.bin >/dev/null
$A shell "umount /sdpe 2>/dev/null; dd if=/tmp/p3entry.bin of=/dev/block/mmcblk1 bs=1 seek=478 count=16 conv=notrunc 2>/dev/null && sync && \
          (blockdev --rereadpt /dev/block/mmcblk1 || busybox blockdev --rereadpt /dev/block/mmcblk1); sleep 2; grep mmcblk1 /proc/partitions"
# start with an empty overlay
$A shell 'dd if=/dev/zero of=/dev/block/mmcblk1p3 bs=512 count=1 2>/dev/null && sync && echo "partition 3: ready (empty overlay)"'
