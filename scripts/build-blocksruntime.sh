#!/bin/bash
# Build libBlocksRuntime (needed by ld64) into the toolchain prefix, no root needed.
set -euo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
PREFIX=$IOS/toolchain
cd $IOS/src
[ -d blocksruntime ] || git -c core.autocrlf=false clone --depth 1 https://github.com/mackyle/blocksruntime.git
cd blocksruntime
git log -1 --format='blocksruntime %H %cd'
CC=clang ./buildlib
mkdir -p $PREFIX/lib $PREFIX/include
cp libBlocksRuntime.a $PREFIX/lib/
cp BlocksRuntime/Block.h BlocksRuntime/Block_private.h $PREFIX/include/
ls -la $PREFIX/lib $PREFIX/include
