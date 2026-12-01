#!/bin/bash
# WIPE the goyawifi microSD card and set it up for the iOS port. Run from Git Bash with
# MSYS_NO_PATHCONV=1, tablet in TWRP. DESTROYS EVERYTHING ON THE CARD (Windows RT included).
#
# Result: MBR, FAT32 partition 1 "DARWIN" from 4 MiB (2 GiB, or the whole card with --no-root), with
#   \EFI\BOOT\BOOTARM.EFI        GoyaDarwinBoot.efi: the firmware's removable-media default, so it
#                                starts by itself (if it returns, the firmware falls back to the Shell)
#   \EFI\Microsoft\Boot\BCD      placeholder: the firmware saves goyalog only to the volume that has it
#   \goya\logs\                  where those logs land (boot-NNNN-<state>.txt)
#   \darwin\...                  build/card/darwin (stage-card.sh)
# and partition 2, type 0xAF (Apple_HFS), ROOT_MB (default 1024, the size build-rootfs.sh makes) long: the root filesystem for
# rd=disk0s2, written by push-root.sh.
# Usage: format-card.sh --yes-wipe-the-card [--no-root]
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
if [ "${2:-}" = --no-root ]; then
  SIZE=$((SECTORS - START)); START2=0; SIZE2=0; TYPE2=00
else
  SIZE=$((2 * 1024 * 2048)); START2=$((START + SIZE)); SIZE2=$((${ROOT_MB:-1024} * 2048)); TYPE2=af
fi
echo "card: $KB KiB, partition 1 = LBA $START + $SIZE (FAT32 LBA), partition 2 = LBA $START2 + $SIZE2 (type 0x$TYPE2)"

$A shell 'umount /sdpe 2>/dev/null; umount /dev/block/mmcblk1p1 2>/dev/null; umount /dev/block/mmcblk1p2 2>/dev/null; true'

# MBR: no boot code, disk signature "DARW", entry 1 type 0x0C (FAT32 LBA), entry 2 type 0xAF or empty,
# CHS fields maxed.
le32() { printf '\\x%02x\\x%02x\\x%02x\\x%02x' $(($1 & 255)) $(($1 >> 8 & 255)) $(($1 >> 16 & 255)) $(($1 >> 24 & 255)); }
MBR=$IOS/build/card/darwin-mbr.bin     # not /tmp: adb.exe cannot see Git Bash's /tmp
{ head -c 440 /dev/zero; printf "$(le32 0x44415257)\\x00\\x00"
  printf "\\x00\\xfe\\xff\\xff\\x0c\\xfe\\xff\\xff$(le32 $START)$(le32 $SIZE)"
  if [ $SIZE2 -gt 0 ]; then printf "\\x00\\xfe\\xff\\xff\\x$TYPE2\\xfe\\xff\\xff$(le32 $START2)$(le32 $SIZE2)"
  else head -c 16 /dev/zero; fi
  head -c 32 /dev/zero; printf "\\x55\\xaa"; } > "$MBR"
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
