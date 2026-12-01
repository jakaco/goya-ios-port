#!/bin/bash
# Build GoyaDarwinBoot.efi from the wt-rebase working tree (uncommitted changes included).
# The tree is copied into the WSL filesystem (LF endings, fast builds); edk2 is $HOME/goya-edk2,
# the same one wsl-build-winrt.sh uses. Output: build/goyadarwinboot/GoyaDarwinBoot.efi
# Usage: build-goyadarwinboot.sh [DEBUG|RELEASE]   (default RELEASE)
set -euo pipefail
T=${1:-RELEASE}
IOS=/mnt/j/edk2-goyawifi/ios-port
SRC=/mnt/j/edk2-goyawifi/wt-rebase
B=$HOME/goya-darwinboot
EDK2=$HOME/goya-edk2
mkdir -p "$B"
rsync -a --delete --exclude workspace --exclude out --exclude .git "$SRC/" "$B/"
# LF endings like the git checkout wsl-build-winrt.sh uses
find "$B/Platform" "$B/Silicon" -type f \( -name '*.dsc' -o -name '*.dec' -o -name '*.inf' -o -name '*.fdf' \
  -o -name '*.c' -o -name '*.h' -o -name '*.S' -o -name '*.asl' -o -name '*.uni' \) -exec sed -i 's/\r$//' {} +
export WORKSPACE=$B/workspace PACKAGES_PATH=$EDK2:$B GCC_ARM_PREFIX=arm-linux-gnueabi-
mkdir -p "$WORKSPACE"
cd "$EDK2"; set +eu; . ./edksetup.sh >/dev/null 2>&1; set -eu
cd "$WORKSPACE"
build -a ARM -t GCC -b "$T" -n "$(nproc)" -p Platform/Samsung/GoyaWifiPkg/GoyaWifi.dsc \
      -m Platform/Samsung/GoyaWifiPkg/Application/GoyaDarwinBoot/GoyaDarwinBoot.inf
mkdir -p "$IOS/build/goyadarwinboot"
cp "$WORKSPACE/Build/GoyaWifi/${T}_GCC/ARM/GoyaDarwinBoot.efi" "$IOS/build/goyadarwinboot/"
ls -l "$IOS/build/goyadarwinboot/GoyaDarwinBoot.efi"
