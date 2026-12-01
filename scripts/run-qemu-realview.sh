#!/bin/bash
# Boot GenericBooter (with embedded XNU, ramdisk, device tree) on QEMU RealView PB-A8.
# The uImage makes QEMU use its Linux boot path, which passes ATAGS in r2
# (GenericBooter halts without them); -append reaches XNU as its boot-args.
# Serial console goes to stdout.
# Usage: run-qemu-realview.sh [seconds] [boot-args]
IOS=/mnt/j/edk2-goyawifi/ios-port
ARGS=${2:-"rd=md0 -v serial=3 debug=0x14e"}
timeout ${1:-60} qemu-system-arm -M realview-pb-a8 -cpu cortex-a8 -m 512M \
  -kernel $IOS/build/genericbooter/uImage -append "$ARGS" \
  -audio none -nographic -serial mon:stdio -no-reboot
echo "qemu exit=$?"
