#!/bin/bash
# Build cctools-port (ld64, as, nm, strip, lipo, libtool...) for an arm-apple-darwin target.
set -euo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
PREFIX=$IOS/toolchain
mkdir -p $IOS/src $PREFIX
cd $IOS/src
[ -d cctools-port ] || git -c core.autocrlf=false clone --depth 1 https://github.com/tpoechtrager/cctools-port.git
cd cctools-port
git log -1 --format='cctools-port %H %cd'
cd cctools
[ -f configure ] || ./autogen.sh
mkdir -p $IOS/build/cctools && cd $IOS/build/cctools
CPPFLAGS="-I$PREFIX/include" LDFLAGS="-L$PREFIX/lib -Wl,-rpath,$PREFIX/lib" CC=clang CXX=clang++ $IOS/src/cctools-port/cctools/configure \
  --prefix=$PREFIX --target=arm-apple-darwin11 --with-llvm-config=/usr/bin/llvm-config-18
make -j16
make install
ls $PREFIX/bin
