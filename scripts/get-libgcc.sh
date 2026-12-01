#!/bin/bash
# Copy an armv7-a EABI libgcc.a (for linking GenericBooter) into the toolchain.
set -euo pipefail
S=$HOME/android7-goyawifi/toolchains/arm-linux-androideabi-4.7/lib/gcc/arm-linux-androideabi/4.7/armv7-a/libgcc.a
D=/mnt/j/edk2-goyawifi/ios-port/toolchain/lib/armv7a-eabi
mkdir -p $D
cp "$S" $D/libgcc.a
cat > $D/README.txt <<R
libgcc.a: GCC 4.7 armv7-a EABI soft-float, from the Android NDK
arm-linux-androideabi-4.7 toolchain (GPL with the GCC runtime exception).
Used only to link GenericBooter. sha256 $(sha256sum "$S" | cut -d' ' -f1)
R
cat $D/README.txt
