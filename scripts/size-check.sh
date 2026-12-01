#!/bin/bash
D=/mnt/j/edk2-goyawifi/ios-port/build/card/darwin
for f in mach_kernel ramdisk.dmg; do
  printf '%-12s raw %9d  lzma %9d\n' $f $(stat -c %s $D/$f) $(xz --format=lzma -9 -c $D/$f | wc -c)
done
