#!/bin/bash
# Wrap mach_kernel and the darwin-on-arm debug ramdisk as Image3 for GenericBooter.
set -euo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
T=$IOS/toolchain
OUT=$IOS/build/boot/realview
K=${1:-$IOS/build/xnu/obj/DEBUG_ARM_ARMPBA8/mach_kernel}
mkdir -p $OUT
$T/bin/image3maker -f $K -t krnl -o $OUT/Mach.img3 | tail -1
$T/bin/image3maker -f $IOS/src/ramdisk/ramdisk.dmg -t rdsk -o $OUT/Ramdisk.img3 | tail -1
ls -la $OUT
