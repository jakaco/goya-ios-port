#!/bin/bash
# Build the XNU host tools (migcom/mig, setsegname, kextsymboltool, unifdef) and an
# xcrun shim into the toolchain prefix. No root needed.
set -euo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
PREFIX=$IOS/toolchain
DEPS=$IOS/src/xnu-deps-linux
B=$IOS/build/xnu-deps
rm -rf $B; mkdir -p $B $PREFIX/bin $PREFIX/libexec $PREFIX/xbin

# --- migcom: 64-bit host build, armv7 (ILP32) target sizes pinned ---
cp -r $DEPS/bootstrap_cmds-60/migcom.tproj $B/migcom
cd $B/migcom
# Host sizeof() of these types differs on LP64; armv7 needs the ILP32 values.
sed -i 's/sizeof(mach_msg_descriptor_t)/MIG_TARGET_DESCRIPTOR_SIZE/g' type.c
sed -i 's/#define itWordAlign     sizeof(void \*)/#define itWordAlign     MIG_TARGET_PTR_SIZE/' type.h
sed -i 's/sizeof(char \*)/MIG_TARGET_PTR_SIZE/g' user.c
# K&R definition uses int where the prototype says boolean_t; modern clang rejects it.
sed -i 's/^    int where, what;/    boolean_t where, what;/' utils.c
# SkipVFPrintf assumes i386 va_list semantics (each call restarts at the first vararg).
# On x86-64 the va_list is shared, so callers like WriteCopyType read past their args
# and crash. Give each call its own copy.
sed -i '/^SkipVFPrintf(file, fmt, pvar)$/,/^{$/{s/^SkipVFPrintf(file, fmt, pvar)$/SkipVFPrintf(file, fmt, pvar0)/;s/^    va_list pvar;$/    va_list pvar0;/;s/^{$/{\n    va_list pvar;\n    va_copy(pvar, pvar0);/}' utils.c
grep -q 'va_copy(pvar, pvar0)' utils.c
cat > mig_target.h <<'H'
/* armv7 (ILP32) sizes for a migcom built on an LP64 host. */
#define MIG_TARGET_PTR_SIZE        4
#define MIG_TARGET_DESCRIPTOR_SIZE 12
H
grep -c MIG_TARGET type.c type.h user.c
yacc -d parser.y -o parser.c
lex lexxer.l
for f in error global header lex.yy mig routine server statement string type user utils parser; do
  clang -O0 -g -w -D__i386__ -DI386 -D__LITTLE_ENDIAN__ -I$DEPS/include -include $DEPS/include/compat.h \
        -include mig_target.h -c $f.c -o $f.o
done
clang *.o -o migcom
install -m 755 migcom $PREFIX/libexec/migcom
install -m 755 mig.sh $PREFIX/bin/mig

# --- setsegname / kextsymboltool ---
cp -r $DEPS/kext-tools $B/kext-tools
for t in setsegname kextsymboltool; do
  cd $B/kext-tools/$t
  clang -O1 -w -I$DEPS/include -c *.c
  clang *.o -o $t -lstdc++ -luuid
  install -m 755 $t $PREFIX/bin/$t
done

# --- unifdef ---
cd $IOS/src
[ -d unifdef ] || git -c core.autocrlf=false clone -q --depth 1 https://github.com/fanf2/unifdef.git
cd unifdef && git log -1 --format='unifdef %H %cd'
make -s unifdef CC=clang
install -m 755 unifdef $PREFIX/bin/unifdef

# --- unprefixed cctools names for clang's Darwin driver (-B) ---
cd $PREFIX/bin
for f in arm-apple-darwin11-*; do ln -sf ../bin/$f $PREFIX/xbin/${f#arm-apple-darwin11-}; done

# 2013-era XNU and its K&R host tools trip clang 16+'s default-error C99 checks.
OLDC="-Wno-error=implicit-function-declaration -Wno-error=implicit-int -Wno-error=int-conversion -Wno-error=incompatible-pointer-types -Wno-error=incompatible-function-pointer-types -Wno-error=cast-align"

# --- host compiler wrapper for XNU's SETUP tools ---
cat > $PREFIX/bin/host-clang <<W
#!/bin/bash
exec clang $OLDC "\$@"
W
chmod +x $PREFIX/bin/host-clang

# --- clang wrappers for the armv7 Darwin target ---
# The relaxations go after "$@" so they win over per-file flags such as
# bsd's -Werror=cast-align. XNU's .s files need cpp (Apple's old driver ran it
# on .s; modern clang does not) and use Apple 'as' syntax (';' as a statement
# separator), so .s inputs are preprocessed and go through cctools 'as'.
for v in clang clang++; do
  extra=""
  # IOKit's C++ still uses 'register' (rejected by C++17, clang's default) and
  # C++98-style narrowing in aggregate initializers.
  [ $v = clang++ ] && extra="-Wno-register -Wno-c++11-narrowing"
  cat > $PREFIX/bin/arm-darwin-$v <<W
#!/bin/bash
ias=""
for a in "\$@"; do case "\$a" in *.s) ias="-no-integrated-as -x assembler-with-cpp";; esac; done
exec $v -target armv7-apple-ios6.0 -B$PREFIX/xbin \$ias "\$@" $OLDC $extra
W
  chmod +x $PREFIX/bin/arm-darwin-$v
done

# --- xcrun shim ---
cat > $PREFIX/bin/xcrun <<'X'
#!/bin/bash
# Minimal xcrun for building XNU on Linux: resolves -find <tool> to the ios-port toolchain.
T=$(cd "$(dirname "$0")/.." && pwd)
while [ $# -gt 0 ]; do
  case "$1" in
    -sdk) shift 2;;
    -verbose|-log) shift;;
    --show-sdk-path) echo /; exit 0;;
    -find) case "$2" in
             clang|cc)  echo $T/bin/arm-darwin-clang;;
             clang++)   echo $T/bin/arm-darwin-clang++;;
             mig|unifdef|setsegname|kextsymboltool) echo $T/bin/$2;;
             flex|bison) command -v $2;;
             *) [ -x $T/xbin/$2 ] && echo $T/xbin/$2 || { echo "xcrun: no $2" >&2; exit 1; };;
           esac; exit 0;;
    *) exec "$@";;
  esac
done
X
chmod +x $PREFIX/bin/xcrun
ls $PREFIX/bin | grep -v '^arm-apple'
