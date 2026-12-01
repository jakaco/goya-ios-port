#!/bin/bash
# Build GenericBooter (RealView, Apple FDT) with clang/lld for arm-none-eabi.
# Images: build/boot/realview/{Mach,Ramdisk,DeviceTree}.img3
set -euo pipefail
IOS=/mnt/j/edk2-goyawifi/ios-port
B=$IOS/build/genericbooter
IMG=${1:-$IOS/build/boot/realview}
rm -rf $B; cp -r $IOS/src/GenericBooter $B; cd $B
# LLVM's assembler only takes UAL mnemonics; the booter's .S files use divided syntax.
bash $IOS/scripts/divided-to-ual.sh $(find arch -name "*.S")
# clang emits per-function/string sections (.text.*, .rodata.str1.*); the 2013
# linker script names only the plain ones, so lld placed the rest overlapping.
sed -i -e 's/^    \*(\.text)$/    *(.text .text.*)/' \
       -e 's/^  \.rodata    : { \*(\.rodata) /  .rodata    : { *(.rodata .rodata.*) /' \
       -e 's/^    \*(\.data)$/    *(.data .data.*)/' \
       -e 's/^   \*(\.bss)$/   *(.bss .bss.*)/' arch/arm/common/linkerscript.lds.S
[ $(grep -cE '\.(text|rodata|data|bss)\.\*' arch/arm/common/linkerscript.lds.S) = 4 ]
# clang lowers struct copies/clears to __aeabi_mem* calls, which GCC's libgcc
# leaves to libc. Map them onto the booter's own memmove/memset. These are
# assembly tail calls: written in C, clang turns memset(d, 0, n) back into
# __aeabi_memclr and the shim recurses until the stack runs into .data.
cat > core/aeabi_mem.S <<'S'
	.syntax unified
	.arm
	.text
	.macro alias name, target
	.globl \name
	.type \name, %function
\name:	b	\target
	.endm
	alias __aeabi_memcpy,  memmove
	alias __aeabi_memcpy4, memmove
	alias __aeabi_memcpy8, memmove
	alias __aeabi_memmove,  memmove
	alias __aeabi_memmove4, memmove
	alias __aeabi_memmove8, memmove
	/* __aeabi_memclr(dest, n) -> memset(dest, 0, n) */
	.macro clr name
	.globl \name
	.type \name, %function
\name:	mov	r2, r1
	mov	r1, #0
	b	memset
	.endm
	clr __aeabi_memclr
	clr __aeabi_memclr4
	clr __aeabi_memclr8
	/* __aeabi_memset(dest, n, c) -> memset(dest, c, n) */
	.macro set name
	.globl \name
	.type \name, %function
\name:	mov	r3, r1
	mov	r1, r2
	mov	r2, r3
	b	memset
	.endm
	set __aeabi_memset
	set __aeabi_memset4
	set __aeabi_memset8
S
# clang folds malloc+memset into calloc; libgcc's unwinder wants abort/raise.
cat > core/libc_extra.c <<'C'
#include <stddef.h>
void *malloc(size_t);
void *memset(void *, int, size_t);
void *calloc(size_t n, size_t s) { void *p = malloc(n * s); if (p) memset(p, 0, n * s); return p; }
void abort(void) { for (;;) ; }
int raise(int sig) { (void)sig; abort(); return 0; }
C
sed -i '1s/^obj-y\t= /obj-y\t= aeabi_mem.o libc_extra.o /' core/Makefile
grep -q 'aeabi_mem.o libc_extra.o' core/Makefile
# The linker script names the image objects directly ('.mach : { images/Mach.o }').
# GNU ld opens such files itself; lld only links files on the command line. Pass
# them on the link line and select their (objcopy-renamed) sections instead.
sed -i -e 's|^  \.mach : { images/Mach\.o }|  .mach : { KEEP(*(.mach)) }|' \
       -e 's|^  \.rdsk : { images/Ramdisk\.o }|  .rdsk : { KEEP(*(.ramdisk)) }|' \
       -e 's|^  \.xmdt : { images/DeviceTree\.o }|  .xmdt : { KEEP(*(.devicetree)) }|' arch/arm/common/linkerscript.lds.S
[ $(grep -c 'KEEP(\*(\.' arch/arm/common/linkerscript.lds.S) = 3 ]
sed -i 's|-Wl,--end-group \${1} -lgcc$|-Wl,--end-group ${1} images/Mach.o images/Ramdisk.o images/DeviceTree.o -lgcc|' scripts/link-vmlinux.sh
grep -q 'images/Mach.o images/Ramdisk.o' scripts/link-vmlinux.sh
cp $IMG/Mach.img3 $IMG/Ramdisk.img3 $IMG/DeviceTree.img3 images/
# The final link runs through $(CC) with -lgcc; libgcc.a (armv7-a EABI) is in the toolchain.
TC=(CC="clang --target=arm-none-eabi -march=armv7-a -mfloat-abi=soft -fno-unwind-tables -fno-asynchronous-unwind-tables -fuse-ld=lld -L$IOS/toolchain/lib/armv7a-eabi" \
    LD="ld.lld -m armelf" AR=llvm-ar NM=llvm-nm OBJCOPY=llvm-objcopy OBJDUMP=llvm-objdump STRIP=llvm-strip \
    HOSTCC=gcc KCFLAGS="-Wno-error -Wno-deprecated-non-prototype")
make "${TC[@]}" alldefconfig >/dev/null
make "${TC[@]}" -j8 2>&1 | tail -30
ls -la $B/*.bin $B/GenericBooter* 2>/dev/null || true
