#!/bin/bash
# Build dtc-AppleDeviceTree (dtc that outputs Apple device trees) and image3maker.
set -euo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
T=$IOS/toolchain
B=$IOS/build/boot-tools
rm -rf $B; mkdir -p $B
cp -r $IOS/src/dtc-AppleDeviceTree $B/dtc
cd $B/dtc
# Upstream builds with -m32 because the Apple DT structs use 'unsigned long' (4 bytes
# on i386). There is no 32-bit libc here, so pin those on-disk fields to 32 bits.
sed -i 's/^\(CFLAGS *=.*\) -m32/\1/; s/^LDFLAGS *= *-m32/LDFLAGS =/' Makefile
sed -i '1i #include <stdint.h>' AppleDeviceTree.c
sed -i 's/^    unsigned long       \(length\|nProperties\|nChildren\);/    uint32_t            \1;/' AppleDeviceTree.c
[ $(grep -cE '^    uint32_t +(length|nProperties|nChildren);' AppleDeviceTree.c) = 3 ]
make -s CC="$T/bin/host-clang -w -fcommon" NO_PYTHON=1 dtc 2>&1 | tail -5
install -m 755 dtc $T/bin/dtc-apple
cp -r $IOS/src/image3maker $B/image3maker
cd $B/image3maker
$T/bin/host-clang -w -O1 image3maker.c -o image3maker 2>&1 | tail -5
install -m 755 image3maker $T/bin/image3maker
$T/bin/dtc-apple -v; $T/bin/image3maker 2>&1 | head -5
