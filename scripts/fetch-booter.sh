#!/bin/bash
set -e
cd /mnt/j/edk2-goyawifi/ios-port/src
for r in GenericBooter DeviceTrees; do
  [ -d $r ] || git -c core.autocrlf=false clone -q --depth 1 https://github.com/darwin-on-arm/$r.git
  (cd $r && git log -1 --format="$r %H %cd")
done
ls GenericBooter; echo; ls DeviceTrees; echo; ls DeviceTrees/* | head -40
