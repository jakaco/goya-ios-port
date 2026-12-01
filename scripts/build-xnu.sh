#!/bin/bash
# Build winocm/xnu-hd2 XNU on Linux with the ios-port toolchain.
# Usage: build-xnu.sh [kernel-config] [machine-config] [extra make args...]
set -uo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
T=$IOS/toolchain
KCFG=${1:-debug}; MCFG=${2:-armpba8}; shift 2 2>/dev/null || true
OUT=$IOS/build/xnu
mkdir -p $OUT/obj $OUT/sym $OUT/dst
export PATH=$T/bin:$T/xbin:$PATH
cd $IOS/src/xnu-hd2/xnu
make TARGET_CONFIGS="$KCFG arm $MCFG" \
  XCRUN=$T/bin/xcrun SDKROOT=/ HOST_SDKROOT=/ HOST_CC="$T/bin/host-clang" \
  OBJROOT=$OUT/obj SYMROOT=$OUT/sym DSTROOT=$OUT/dst \
  MAKEJOBS=-j16 "$@"
