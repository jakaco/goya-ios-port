#!/bin/bash
# Quick look at a built kernel: board symbols, undefined symbols, segment layout.
# Usage: inspect-kernel.sh [mcfg] [symbol regex]
set -euo pipefail
T=/mnt/j/edk2-goyawifi/ios-port/toolchain/bin
MCFG=${1:-PXA988}
K=/mnt/j/edk2-goyawifi/ios-port/build/xnu/obj/DEBUG_ARM_$MCFG/mach_kernel
RE=${2:-'pxa988|PE_init_SocSupport_stub|RealView|ios7leo|ios7lab_register'}
echo "== symbols /$RE/"; $T/arm-apple-darwin11-nm $K | grep -iE "$RE" | head -40 || true
echo "== undefined"; $T/arm-apple-darwin11-nm -u $K | head || true
echo "== header and segments"; $T/arm-apple-darwin11-otool -h $K
$T/arm-apple-darwin11-otool -l $K | grep -E "segname|vmaddr|vmsize|fileoff|cmd LC_UNIXTHREAD|^ *r15|pc" | head -40
