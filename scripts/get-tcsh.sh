#!/bin/bash
# Unpack Ubuntu's tcsh into the toolchain (no root). XNU's SETUP/config/doconf is a tcsh script.
set -euo pipefail
T=/mnt/j/edk2-goyawifi/ios-port/toolchain
D=/mnt/j/edk2-goyawifi/ios-port/build/debs
mkdir -p $D && cd $D
apt-get download tcsh
dpkg-deb -x tcsh_*.deb $D/tcsh-root
install -m 755 $D/tcsh-root/bin/tcsh $T/bin/tcsh
$T/bin/tcsh -c 'echo tcsh ok: $version' | cut -c1-60
