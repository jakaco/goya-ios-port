#!/bin/bash
# WIPE the goyawifi microSD card and set it up for the iOS port. Run from Git Bash with
# MSYS_NO_PATHCONV=1, tablet in TWRP. DESTROYS EVERYTHING ON THE CARD (Windows RT included).
#
# Result: MBR, one FAT32 partition "DARWIN" from 4 MiB to the end of the card, with
#   \EFI\BOOT\BOOTARM.EFI        GoyaDarwinBoot.efi: the firmware's removable-media default, so it
#                                starts by itself (if it returns, the firmware falls back to the Shell)
#   \EFI\Microsoft\Boot\BCD      placeholder: the firmware saves goyalog only to the volume that has it
#   \goya\logs\                  where those logs land (boot-NNNN-<state>.txt)
#   \darwin\...                  build/card/darwin (stage-card.sh)
# Usage: format-card.sh --yes-wipe-the-card
set -euo pipefail
[ "${1:-}" = --yes-wipe-the-card ] || { echo "refusing: pass --yes-wipe-the-card"; exit 1; }
S=47900ae3dafbd000
IOS=$(cd "$(dirname "$0")/.." && pwd)
A="adb -s $S"

# Only ever the removable SD card, never the eMMC (mmcblk0).
NAME=$($A shell 'cat /sys/block/mmcblk1/device/type' | tr -d '\r')
[ "$NAME" = SD ] || { echo "mmcblk1 is not an SD card ($NAME)"; exit 1; }
KB=$($A shell "awk '\$4==\"mmcblk1\"{print \$3}' /proc/partitions" | tr -d '\r')
SECTORS=$((KB * 2))
START=8192
SIZE=$((SECTORS - START))
echo "card: $KB KiB, partition 1 = LBA $START + $SIZE (FAT32 LBA)"

$A shell 'umount /sdpe 2>/dev/null; umount /dev/block/mmcblk1p1 2>/dev/null; umount /dev/block/mmcblk1p2 2>/dev/null; true'

# MBR: no boot code, disk signature "DARW", one entry: type 0x0C (FAT32 LBA), CHS fields maxed.
le32() { printf '\\x%02x\\x%02x\\x%02x\\x%02x' $(($1 & 255)) $(($1 >> 8 & 255)) $(($1 >> 16 & 255)) $(($1 >> 24 & 255)); }
MBR=$IOS/build/card/darwin-mbr.bin     # not /tmp: adb.exe cannot see Git Bash's /tmp
{ head -c 440 /dev/zero; printf "$(le32 0x44415257)\\x00\\x00"
  printf "\\x00\\xfe\\xff\\xff\\x0c\\xfe\\xff\\xff$(le32 $START)$(le32 $SIZE)"
  head -c 48 /dev/zero; printf "\\x55\\xaa"; } > "$MBR"
[ "$(stat -c %s "$MBR")" = 512 ] || { echo "MBR not written"; exit 1; }
$A push "$(cygpath -m "$MBR" 2>/dev/null || echo "$MBR")" /tmp/darwin-mbr.bin >/dev/null
[ "$($A shell 'wc -c < /tmp/darwin-mbr.bin' | tr -d '\r ')" = 512 ] || { echo "MBR not on the tablet"; exit 1; }

# Clear the old partition table area and the first 4 MiB, the end of the card (any backup GPT),
# then write the MBR and make the kernel re-read it.
$A shell "dd if=/dev/zero of=/dev/block/mmcblk1 bs=1048576 count=4 2>/dev/null; \
          dd if=/dev/zero of=/dev/block/mmcblk1 bs=512 seek=$((SECTORS - 2048)) count=2048 2>/dev/null; \
          dd if=/tmp/darwin-mbr.bin of=/dev/block/mmcblk1 bs=512 count=1 conv=notrunc 2>/dev/null; sync; \
          blockdev --rereadpt /dev/block/mmcblk1 || busybox blockdev --rereadpt /dev/block/mmcblk1; sleep 2; \
          grep mmcblk1 /proc/partitions"
$A shell "dd if=/dev/zero of=/dev/block/mmcblk1p1 bs=1048576 count=4 2>/dev/null; \
          mkfs.fat -F 32 -n DARWIN /dev/block/mmcblk1p1 && \
          mkdir -p /sdpe && mount -t vfat /dev/block/mmcblk1p1 /sdpe && \
          mkdir -p /sdpe/EFI/BOOT /sdpe/EFI/Microsoft/Boot /sdpe/goya/logs /sdpe/darwin && \
          echo 'placeholder: the goyawifi firmware saves goyalog to the volume with this file (iOS port card)' > /sdpe/EFI/Microsoft/Boot/BCD && \
          df -h /sdpe | tail -1"

D=$(cygpath -m "$IOS/build/card/darwin" 2>/dev/null || echo "$IOS/build/card/darwin")
$A push "$D/GoyaDarwinBoot.efi" /sdpe/EFI/BOOT/BOOTARM.EFI >/dev/null
for f in GoyaDarwinBoot.efi mach_kernel DeviceTree.bin ramdisk.dmg boot-args.txt SHA256SUMS; do
  $A push "$D/$f" /sdpe/darwin/ | tail -1
done
$A shell 'cd /sdpe/darwin && sha256sum -c SHA256SUMS && cmp GoyaDarwinBoot.efi /sdpe/EFI/BOOT/BOOTARM.EFI && echo "BOOTARM.EFI = GoyaDarwinBoot.efi"; \
          cd /; sync; find /sdpe -type f | sort; umount /sdpe; fsck.fat -n /dev/block/mmcblk1p1 | tail -2'
