#!/bin/bash
# Build libdispatch (needed by ld64) into the toolchain prefix, no root needed.
set -euo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
PREFIX=$IOS/toolchain
cd $IOS/src
[ -d swift-corelibs-libdispatch ] || git -c core.autocrlf=false clone -q --depth 1 https://github.com/swiftlang/swift-corelibs-libdispatch.git
cd swift-corelibs-libdispatch
git log -1 --format='libdispatch %H %cd'
mkdir -p $IOS/build/libdispatch && cd $IOS/build/libdispatch
cmake -G "Unix Makefiles" -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=$PREFIX -DBUILD_TESTING=OFF \
  $IOS/src/swift-corelibs-libdispatch
make -j16
make install
ls $PREFIX/lib
