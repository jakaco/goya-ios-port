#!/bin/bash
# Collect the files GoyaDarwinBoot.efi reads into build/card/darwin/ (copy that folder to the
# root of the card's FAT32 partition; scripts/push-card.sh does it over adb in TWRP).
# Usage: stage-card.sh ["boot-args"]   default: -v debug=0x14e rd=md0 cpus=1
set -euo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
D=$IOS/build/card/darwin
mkdir -p "$D"
cp "$IOS/build/goyadarwinboot/GoyaDarwinBoot.efi"            "$D/"
cp "$IOS/build/xnu/obj/DEBUG_ARM_PXA988/mach_kernel"          "$D/"
cp "$IOS/build/boot/goyawifi/DeviceTree.bin"                  "$D/"
RD=$IOS/build/ramdisk/ramdisk.dmg; [ -f "$RD" ] || RD=$IOS/src/ramdisk/ramdisk.dmg   # build-ramdisk.sh output, else the plain darwin-on-arm ramdisk
cp "$RD" "$D/ramdisk.dmg"
printf '%s\n' "${1:--v debug=0x14e rd=md0 cpus=1 serial=2}"           > "$D/boot-args.txt"
( cd "$D" && sha256sum GoyaDarwinBoot.efi mach_kernel DeviceTree.bin ramdisk.dmg > SHA256SUMS )
ls -la "$D"; cat "$D/boot-args.txt"
