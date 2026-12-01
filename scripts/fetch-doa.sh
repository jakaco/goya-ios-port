#!/bin/bash
set -e
cd /mnt/j/edk2-goyawifi/ios-port/src
for r in dtc-AppleDeviceTree image3maker ramdisk; do
  [ -d $r ] || git -c core.autocrlf=false clone -q --depth 1 https://github.com/darwin-on-arm/$r.git
  (cd $r && git log -1 --format="$r %H %cd")
done
ls image3maker ramdisk; du -sh ramdisk; head -40 ramdisk/README* 2>/dev/null
