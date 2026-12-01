#!/bin/bash
# Compile a darwin-on-arm .dtsi into an Apple device tree and wrap it as DeviceTree.img3.
# Usage: build-devicetree.sh <dtsi: absolute, or relative to src/DeviceTrees> <out-dir>
#   goyawifi: build-devicetree.sh /mnt/j/edk2-goyawifi/ios-port/devicetree/goyawifi.dtsi build/boot/goyawifi
set -euo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
T=$IOS/toolchain
SRC=$IOS/src/DeviceTrees
IN=${1:-ARM/RealView-PB-A8/devicetree.dtsi}
OUT=${2:-$IOS/build/boot/realview}
mkdir -p $OUT
case $IN in /*) ;; *) IN=$SRC/$IN ;; esac
clang -E -P -nostdinc -I$SRC/Include -I$IOS/devicetree -undef -x assembler-with-cpp $IN -o $OUT/devicetree.dts
$T/bin/dtc-apple -O dtb -o $OUT/DeviceTree.bin $OUT/devicetree.dts
$T/bin/image3maker -f $OUT/DeviceTree.bin -t dtre -o $OUT/DeviceTree.img3
ls -la $OUT
xxd $OUT/DeviceTree.bin | head -4 || true
